import AppKit

/// Markierten Text per Stimme ändern: Taste halten, sagen, was passieren soll („mach das kürzer“), loslassen.
///
/// - Der Auftrag wird wie ein Diktat aufgenommen und umgewandelt, das Umschreiben übernimmt ein Sprachmodell auf diesem Mac.
/// - Das Ergebnis ersetzt die Markierung nur, wenn sie noch genau so dasteht. Sonst erscheint es an der Notch.
/// - Weder der Text noch der Auftrag kommen in den Verlauf.
final class VoiceEdit {
    /// Was es von außen braucht. Die Tests setzen Attrappen ein, damit sie nie in eine fremde App greifen.
    struct Output {
        /// Das Sprachmodell für Text; nil, solange es keins gibt. Den Zugriffspunkt setzt `AppDelegate`.
        var model: () -> (any TextModel)? = { nil }
        var find: (@escaping (FieldText.Found) -> Void) -> Void = FieldText.find
        var copySelection: (FieldText.Place, @escaping (FieldText.Selection?) -> Void) -> Void = FieldText.copySelection
        var replace: (FieldText.Selection, String, _ isWanted: @escaping () -> Bool, @escaping (FieldText.Outcome) -> Void) -> Void = {
            FieldText.replace($0, with: $1, isWanted: $2, then: $3)
        }
        var putBack: (FieldText.Replacement, @escaping (Bool) -> Void) -> Void = FieldText.putBack
        var copy: (String) -> Void = TextInsertion.copy
        var isAway: () -> Bool = { ScreenLock.isAway }
        var autoInsert: () -> Bool = { Settings.autoInsert }
        var vocabulary: () -> Vocabulary = { DictionaryStore.shared.vocabulary }
        var play: (Sound) -> Void = { $0.play() }
    }

    enum Activity { case none, listening, working }

    enum Timing {
        static let holdDelay = 0.2         // so lange warten, damit ⌥L (@) & Co. nichts auslösen
        static let hintDelay = 0.5         // Hinweise erst, wenn die Taste sicher absichtlich gehalten wird
        static let slowApp = 0.6           // so lange gehalten, und die App hat noch nicht geantwortet
        static let shortcutWindow = 0.6    // danach meldet Steno, dass eine weitere Taste abgebrochen hat
        static let shortest = 0.3
        static let maximum = 60.0          // ein Auftrag ist ein Satz, kein Diktat
        static let undoWindow = 10.0 * 60
    }
    /// Länger darf die Markierung nicht sein: Kleine Modelle auf dem Mac verlieren sonst den Faden.
    static let longestText = 8_000
    /// Auf manchen Macs passt weniger auf einmal in das Modell.
    private var longestText: Int { min(Self.longestText, output.model().flatMap { ($0 as? VoiceRewriter)?.longestText } ?? Self.longestText) }

    var output: Output
    /// So lange darf das Modell brauchen.
    var patience = 60.0
    /// Das Diktat ist gerade beschäftigt, oder das Menü ist offen.
    var isBlocked: () -> Bool = { false }
    /// Falls das Entsperren des Macs nicht gemeldet wurde: noch einmal nachsehen.
    var wake: () -> Void = {}
    var transcriber: () -> DictationTranscriber? = { nil }
    var notReadyReason: () -> String = { "" }
    var onActivity: (Activity) -> Void = { _ in }

    private let overlay: NotchOverlay
    private let microphone: DictationMicrophone
    private let media: MediaPause?

    private enum Phase {
        case idle
        case pressed   // Taste unten, es wird noch nachgesehen
        case listening
        case working
    }
    private var phase = Phase.idle {
        didSet {
            switch phase {
            case .idle, .pressed: onActivity(.none)
            case .listening: onActivity(.listening)
            case .working: onActivity(.working)
            }
        }
    }
    /// Jeder Tastendruck bekommt eine Nummer. Was zu einer älteren gehört, kommt zu spät und zählt nicht mehr.
    private var run = 0
    private var pressedAt: TimeInterval = 0
    private var startedAt = Date.distantPast
    private var found: FieldText.Found?
    private var selection: FieldText.Selection?
    private var instruction: String?
    private var rewriting: Task<Void, Never>?
    private var timers: [DispatchWorkItem] = []
    private var last: (replacement: FieldText.Replacement, date: Date)?
    private var isUndoing = false

    init(overlay: NotchOverlay, microphone: DictationMicrophone = Microphone(), media: MediaPause? = MediaPause(), output: Output = Output()) {
        self.overlay = overlay
        self.microphone = microphone
        self.media = media
        self.output = output
        microphone.onLevel = { [weak overlay] level in DispatchQueue.main.async { overlay?.model.push(level: level) } }
        microphone.onListening = { output.play(.start) }
        microphone.onFailure = { [weak self] _ in
            guard let self, self.phase == .listening else { return }
            self.end(with: L("Mikrofon lässt sich nicht starten"))
        }
    }

    /// Verbindet es mit Tastatur und Diktat. Beide teilen sich Anzeige und Modell, deshalb läuft immer nur eins.
    func connect(to dictation: Dictation, keys: HotKeyMonitor, listening: @escaping (Bool) -> Void) {
        transcriber = { [weak dictation] in dictation?.transcriber }
        notReadyReason = { [weak dictation] in dictation?.notReadyReason ?? "" }
        isBlocked = { [weak dictation] in dictation.map { $0.isBusy || $0.menuIsOpen } ?? true }
        wake = { [weak dictation] in dictation?.resumeAfterSystemEvent() }
        keys.editKeyHandler = { [weak self] in self?.keyChanged($0) }
        var wasListening = false
        onActivity = { [weak keys] activity in
            keys?.isEditing = activity != .none
            guard (activity == .listening) != wasListening else { return }
            wasListening = activity == .listening
            listening(wasListening)
        }
        // Gesperrt, Ruhezustand, anderer Benutzer: nichts mehr hören und nichts mehr einsetzen.
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.cancel() }
        }
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            self?.cancel()
        }
    }

    // MARK: Tasten

    func keyChanged(_ event: HotKeyMonitor.EditKeyEvent) {
        switch event {
        case .down(let time):
            wake()
            guard phase == .idle, !isBlocked() else { return }
            run += 1
            pressedAt = time
            found = nil
            phase = .pressed
            later(Timing.holdDelay) { $0.look() }
        case .chord(let time):
            // Ein Tastenkürzel wie ⌥L, kein Auftrag. Auch später: Wer nebenbei tippt oder klickt, verliert die Markierung.
            guard phase == .pressed || phase == .listening else { return }
            if time - pressedAt < Timing.shortcutWindow { cancel() } else { end(with: L("Abgebrochen"), seconds: 1) }
        case .up(let time):
            if phase == .listening {
                finish()
            } else if phase == .pressed {
                if time - pressedAt < Timing.slowApp { reset() } else { end(with: L("Die App antwortet gerade nicht. Versuch es gleich noch einmal.")) }
            }
        }
    }

    /// Tasten, die sonst dem Diktat gehören. true: Sie gelten hier, das Diktat soll sie nicht sehen.
    func takes(_ event: HotKeyMonitor.Event) -> Bool {
        guard phase == .listening || phase == .working else { return false }
        switch event {
        case .escape:
            end(with: L("Abgebrochen"), seconds: 1)
            return true
        case .note:
            return false
        default:
            return phase == .listening
        }
    }

    var isBusy: Bool { phase != .idle }

    /// Wer jetzt diktiert, will nicht warten, bis das Modell fertig ist. Ein bloßes ⌥L (@) bricht dagegen nichts ab.
    func dictationStarted() {
        if phase == .working { cancel() }
    }

    /// Beim Beenden: Angehaltene Musik soll weiterspielen.
    func shutdown() {
        cancel()
        media?.resumeNow()
    }

    /// Bricht ohne Meldung ab.
    func cancel() {
        guard phase != .idle else { return }
        let wasVisible = phase != .pressed
        reset()
        if wasVisible { overlay.hide() }
    }

    private func reset() {
        run += 1
        cancelTimers()
        rewriting?.cancel()
        rewriting = nil
        (found, selection, instruction) = (nil, nil, nil)
        if phase == .listening { stopMicrophone() }
        phase = .idle
    }

    private func cancelTimers() {
        timers.forEach { $0.cancel() }
        timers = []
    }

    private func end(with message: String, seconds: Double = 2.5) {
        reset()
        overlay.showMessage(message, seconds: seconds)
    }

    /// Nur, solange derselbe Tastendruck noch gilt.
    private func later(_ seconds: Double, _ action: @escaping (VoiceEdit) -> Void) {
        let current = run
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.run == current else { return }
            action(self)
        }
        timers.append(work)
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    // MARK: Zuhören

    private func look() {
        guard phase == .pressed, !output.isAway() else { return reset() }
        guard transcriber() != nil else { return hint(notReadyReason()) }
        guard let model = output.model() else { return hint(L("Zum Ändern per Stimme fehlt noch das Sprachmodell für Text.")) }
        guard model.isReady else { return hint(L("Das Sprachmodell für Text ist noch nicht bereit.")) }
        let current = run
        output.find { [weak self] found in
            guard let self, self.run == current, self.phase == .pressed else { return }
            switch found {
            case .secure: self.hint(L("Bei Passwörtern und sicherer Eingabe ändert Steno nichts."))
            case .nothing: self.hint(L("Markier zuerst den Text, den du ändern möchtest."))
            case .selection(let selection) where selection.text.count > self.longestText:
                self.hint(L("Die Markierung ist zu lang. Möglich sind höchstens %lld Zeichen.", self.longestText))
            case .selection, .unclear:
                self.found = found
                self.listen()
            }
        }
    }

    /// Wer nur ein Sonderzeichen tippt, soll keine Hinweise sehen.
    private func hint(_ message: String) {
        later(Timing.hintDelay - Timing.holdDelay) {
            // Steht noch ein Diktat zum Kopieren da, ist das wichtiger.
            if case .result = $0.overlay.model.state { $0.reset() } else { $0.end(with: message, seconds: 3) }
        }
    }

    private func listen() {
        phase = .listening
        startedAt = .now
        overlay.showRecording(handsFree: false, since: startedAt)
        microphone.startInBackground()
        later(0.35) { $0.media?.pause() }
        later(Timing.maximum) { $0.end(with: L("Abgebrochen"), seconds: 1) }
    }

    @discardableResult
    private func stopMicrophone() -> [Float] {
        let samples = microphone.stop()
        media?.resume()
        return samples
    }

    private func finish() {
        let isIncomplete = microphone.isIncomplete
        let samples = stopMicrophone()
        phase = .working
        cancelTimers()
        guard Date.now.timeIntervalSince(startedAt) >= Timing.shortest, samples.count >= 4_000 else { return cancel() }
        guard let transcriber = transcriber() else { return end(with: notReadyReason(), seconds: 3) }
        // Ein halber Auftrag kann etwas ganz anderes bedeuten.
        guard !isIncomplete else { return end(with: L("Das Mikrofon ist ausgefallen. Dein Text ist unverändert.")) }
        output.play(.stop)
        overlay.showWorking()
        let current = run
        switch found {
        case .selection(let selection): self.selection = selection
        case .unclear(let place):
            output.copySelection(place) { [weak self] selection in
                guard let self, self.run == current else { return }
                guard let selection else { return self.end(with: L("Markier zuerst den Text, den du ändern möchtest."), seconds: 3) }
                guard selection.text.count <= self.longestText else {
                    return self.end(with: L("Die Markierung ist zu lang. Möglich sind höchstens %lld Zeichen.", self.longestText), seconds: 3)
                }
                self.selection = selection
                self.rewriteIfComplete()
            }
        default: return cancel()
        }
        let vocabulary = output.vocabulary()
        let language = SpeechLanguage.current
        transcriber.transcribe(samples, words: vocabulary.words, language: language.whisperCode, cancellation: nil) { [weak self] raw in
            TextCleanup.queue.async {
                // Ohne Diktierbefehle: „Streich den letzten Satz“ ist hier ein Auftrag an das Modell.
                let text = TextCleanup.apply(raw, vocabulary, language: language.whisperCode, swiss: language == .swissGerman)
                DispatchQueue.main.async {
                    guard let self, self.run == current else { return }
                    guard !text.isEmpty, !Segments.isOnlyGaps(text) else { return self.end(with: L("Nichts verstanden"), seconds: 1.2) }
                    self.instruction = text
                    self.rewriteIfComplete()
                }
            }
        }
    }

    // MARK: Umschreiben

    /// Sobald sowohl der Auftrag verstanden als auch die Markierung gelesen ist.
    private func rewriteIfComplete() {
        guard phase == .working, rewriting == nil, let selection, let instruction else { return }
        guard let model = output.model(), model.isReady else { return end(with: L("Das Sprachmodell für Text ist noch nicht bereit.")) }
        let current = run
        let (before, core, after) = Self.split(selection.text)
        rewriting = Task { @MainActor [weak self] in
            let result = try? await model.rewrite(core, instruction: instruction)
            guard let self, self.run == current else { return }
            self.deliver(result, around: (before, core, after), to: selection)
        }
        later(patience) { $0.end(with: L("Das hat zu lange gedauert. Dein Text ist unverändert.")) }
    }

    private func deliver(_ result: String?, around parts: (before: String, core: String, after: String), to selection: FieldText.Selection) {
        cancelTimers()  // ab hier dauert nur noch das Einsetzen, und das meldet sich selbst
        var new = result?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if SpeechLanguage.current == .swissGerman { new = new.replacingOccurrences(of: "ß", with: "ss") }
        guard !new.isEmpty else { return end(with: L("Das hat nicht geklappt. Dein Text ist unverändert.")) }
        guard new != parts.core else { return end(with: L("Dein Text ist unverändert geblieben."), seconds: 1.5) }
        let text = parts.before + new + parts.after
        guard output.autoInsert() else {
            reset()
            output.copy(new)
            return overlay.showResult(new, copied: true)
        }
        // Etwa eine Webseite oder ein Terminal. Bilder in der Markierung gingen beim Ersetzen verloren.
        guard selection.place.isEditable, !selection.text.contains("\u{FFFC}") else {
            reset()
            return overlay.showResult(new)
        }
        let current = run
        output.replace(selection, text, { [weak self] in self?.run == current }) { [weak self] outcome in
            guard let self else { return }
            switch outcome {
            case .replaced(let replacement):
                self.last = (replacement, .now)
                // Kam Esc einen Augenblick zu spät, ist der Text trotzdem geändert – dann soll das auch dastehen.
                if self.run == current || (self.phase == .idle && !self.isBlocked()) { self.end(with: L("Geändert. ⌘Z nimmt es zurück."), seconds: 2) }
            case .moved:
                if self.run == current { self.show(new, after: L("Die Markierung ist nicht mehr da. Hier ist der neue Text:")) }
            }
        }
    }

    /// Leerzeichen und Umbrüche am Rand der Markierung bleiben, wie sie sind.
    static func split(_ text: String) -> (before: String, core: String, after: String) {
        let before = text.prefix(while: \.isWhitespace)
        let rest = text.dropFirst(before.count)
        let after = String(rest.reversed().prefix(while: \.isWhitespace).reversed())
        return (String(before), String(rest.dropLast(after.count)), after)
    }

    /// Meldung und Text passen nicht zugleich in die Anzeige.
    private func show(_ text: String, after message: String) {
        end(with: message, seconds: 2)
        showWhenFree(text, in: 1.8)
    }

    /// Hat inzwischen ein Diktat oder ein neuer Auftrag angefangen, gehört dem die Anzeige. Der Text wartet, bis sie frei ist.
    private func showWhenFree(_ text: String, in seconds: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self else { return }
            switch self.overlay.model.state {
            case .hidden, .meeting, .message:
                if !self.isBusy, !self.isBlocked(), !self.output.isAway() { return self.overlay.showResult(text) }
            case .recording, .working, .result: break
            }
            self.showWhenFree(text, in: 1)
        }
    }

    // MARK: Zurücknehmen

    var canUndo: Bool { phase == .idle && last.map { Date.now.timeIntervalSince($0.date) < Timing.undoWindow } ?? false }

    /// Holt den alten Text zurück. Geht das im Feld nicht mehr, erscheint er an der Notch zum Kopieren.
    func undo() {
        guard canUndo, !isUndoing, let replacement = last?.replacement else { return }
        isUndoing = true
        output.putBack(replacement) { [weak self] done in
            guard let self else { return }
            self.isUndoing = false
            self.last = nil
            if done {
                self.overlay.confirm(L("Zurückgenommen"))
            } else {
                self.overlay.confirm(L("Das ließ sich nicht mehr ersetzen. Hier ist der alte Text:"))
                self.showWhenFree(replacement.original, in: 1.5)
            }
        }
    }

    /// Nach „Verlauf löschen“ soll auch hier nichts mehr übrig sein.
    func forget() { last = nil }
}
