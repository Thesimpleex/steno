import AppKit
import Carbon.HIToolbox

/// Der ganze Ablauf: Taste → Aufnahme → Sprachmodell → Nachbearbeitung → einfügen oder an der Notch zeigen.
///
/// - Taste (Standard ⌥) halten: Aufnahme läuft, bis sie losgelassen wird.
/// - Zweimal tippen: freihändig, bis noch einmal getippt wird. Esc bricht immer ab.
/// - Return während der Aufnahme: nach dem Einfügen abschicken.
/// - Fällt das Mikrofon aus oder wird der Mac gesperrt, wird umgewandelt, was bis dahin gesagt wurde.
final class Dictation {
    private enum Mode { case idle, holding, handsFree }
    /// Was einer Aufnahme dazwischenkam. Ihr Text wird nie abgeschickt.
    private enum Interruption {
        /// Der Mac wurde gesperrt, bevor der Text da war: Er wird nur gezeigt, nie eingefügt – wo der Cursor danach steht,
        /// weiß niemand.
        case locked
        /// Das Mikrofon fiel aus, im Text kann etwas fehlen.
        case microphone
    }

    /// Eine fertige Aufnahme auf dem Weg zum Text.
    private struct Take {
        var samples: [Float]
        var send: TextInsertion.Receiver?
        var interruption: Interruption?
        /// `locks` beim Ende der Aufnahme.
        var locks: Int
    }

    /// Was das Diktat von außen braucht. Die Tests setzen Attrappen ein, damit sie nie in eine fremde App schreiben.
    struct Output {
        var inspect: (_ probe: Bool, _ done: @escaping (TextInsertion.Target) -> Void) -> Void = { TextInsertion.inspect(probe: $0, then: $1) }
        var paste: (_ text: String, _ target: TextInsertion.Target, _ send: Bool, _ missed: @escaping () -> Void,
                    _ pasted: @escaping (_ sent: Bool) -> Void) -> Void = {
            TextInsertion.paste($0, into: $1, send: $2, missed: $3, pasted: $4)
        }
        var copy: (String) -> Void = TextInsertion.copy
        var isSecure: () -> Bool = { IsSecureEventInputEnabled() }
        var isAway: () -> Bool = { ScreenLock.isAway }
        var receiver: () -> TextInsertion.Receiver = { TextInsertion.keyboardReceiver }
        var pressReturn: (TextInsertion.Receiver) -> Void = TextInsertion.pressReturn(in:)
        var vocabulary: () -> Vocabulary = { DictionaryStore.shared.vocabulary }
        var autoInsert: () -> Bool = { Settings.autoInsert }
        var liveText: () -> Bool = { Settings.liveText }
        var play: (Sound) -> Void = { $0.play() }
        var polish = DictationPolish.shared
        var commands: () -> Bool = { Settings.dictationCommands }
        var takeBack: (_ text: String, _ kept: String, _ target: TextInsertion.Target, _ done: @escaping (Bool) -> Void) -> Void = {
            FieldText.takeBack($0, keeping: $1, in: $2, then: $3)
        }
    }

    var transcriber: DictationTranscriber? {
        didSet {
            // Wurde während eines Modellwechsels diktiert, jetzt nachholen.
            if transcriber != nil, let take = queuedAudio {
                queuedAudio = nil
                transcribe(take)
            }
        }
    }
    var notReadyReason = ""
    var hotKey = HotKey.leftOption
    var onRecordingChanged: ((Bool) -> Void)?
    /// Nur im Speicher – auch wenn der Verlauf ausgeschaltet ist, geht ⌃⌥V.
    private(set) var lastText: String?
    /// Das zuletzt eingefügte Diktat, wie es im Textfeld steht – für „streich das“.
    private var inserted: (text: String, target: TextInsertion.Target, date: Date)?
    /// Solange gehört die Anzeige dem Diktat, und es lässt sich kein Text per Stimme ändern: Aufnahme oder Umwandlung läuft,
    /// ein Text ist auf dem Weg ins Feld oder wartet darauf, gezeigt zu werden, oder ein Doppeltipp hat gerade begonnen.
    var isBusy: Bool {
        mode != .idle || working > 0 || queuedAudio != nil || inspecting > 0 || Date.now < settled || pendingResult != nil || heldResult != nil
            || lastTap.map { ProcessInfo.processInfo.systemUptime - $0 < Timing.doubleTap } ?? false
    }
    private var inspecting = 0
    private var settled = Date.distantPast

    /// Solange das Menü in der Menüleiste offen ist, heißt ⌥ dort „kopieren“ und startet kein Diktat.
    var menuIsOpen = false {
        didSet {
            // Wer ⌥ schon vor dem Klick auf das Symbol hielt, wollte ins Menü und nicht diktieren.
            if menuIsOpen, mode == .holding, Date.now.timeIntervalSince(startedAt) < Timing.menuCancels { cancelRecording() }
        }
    }

    let overlay = NotchOverlay()
    private let microphone: DictationMicrophone
    private let media: MediaPause?
    private let history: HistoryStore
    private let output: Output

    private var mode = Mode.idle { didSet { onRecordingChanged?(mode != .idle) } }
    // Tastenzeiten als Systemlaufzeit, so wie der Tastatur-Thread sie gemessen hat.
    private var pressedAt: TimeInterval = 0
    private var lastTap: TimeInterval?
    private var chordInPress = false
    private var startedAt = Date.distantPast
    /// Nach Esc bleibt die Aufnahme 3 s zum Fortsetzen liegen – falls der Abbruch ein Versehen war.
    private var resumable: (samples: [Float], duration: TimeInterval, incomplete: Bool)?
    private var resumed: (samples: [Float], duration: TimeInterval, incomplete: Bool)?
    /// Kam fertig, während schon die nächste Aufnahme lief – wird danach gezeigt.
    private var pendingResult: String?
    /// Wurde unterbrochen (Sperre, Mikrofon) – wird gezeigt, sobald jemand hinsieht, aber nie mit dem nächsten Diktat eingefügt.
    private var heldResult: String?
    /// Wie oft gesperrt wurde. Hat sich das geändert, bis ein Text da ist, wird er nicht mehr eingefügt.
    private var locks = 0
    /// Gesperrt, Bildschirm aus, Ruhezustand oder anderer Benutzer: nicht zuhören, nichts einfügen, Texte aufheben.
    private var away = false { didSet { TextInsertion.isPaused = away } }
    private var unlockCheck: DispatchWorkItem?
    private var spacing = Spacing()
    private var pendingStart: DispatchWorkItem?
    private var pendingMediaPause: DispatchWorkItem?
    private var recordingLimit: DispatchWorkItem?
    private var resumeExpiry: DispatchWorkItem?
    private var afterMessage: DispatchWorkItem?
    /// Hält den Bildschirm wach, solange aufgenommen wird – sonst würde die Sperre eine lange Aufnahme beenden.
    private var awake: NSObjectProtocol?
    /// Aufnahme, die fertig wurde, während gerade das Modell gewechselt wurde.
    private var queuedAudio: Take?
    /// Während der Aufnahme kam Return: Der Text wird nach dem Einfügen abgeschickt – aber nur in der App, die beim
    /// Druck auf Return die Tastatur hatte.
    private var sendAfterwards: TextInsertion.Receiver?
    /// Return kam erst, als die Aufnahme schon vorbei war, ihr Text aber noch umgewandelt wird: Es gilt für diesen Text.
    private var lateSend: TextInsertion.Receiver?
    /// Bei längeren Aufnahmen läuft das Mikrofon nach dem Loslassen kurz weiter: Wer die Taste nur aus Versehen
    /// losgelassen hat und gleich wieder drückt, diktiert einfach weiter.
    private var releaseGrace: DispatchWorkItem?
    /// Die dabei schon vorgezogene Umwandlung – so kostet die Schonfrist keine Wartezeit.
    private var graceEarly: (id: Int, text: String?, original: String?, cancellation: Cancellation)?
    private var graceInterruption: Interruption?
    /// Zum Mitlesen: Während der Aufnahme wird immer wieder umgewandelt, was bisher gesagt wurde.
    private var live: (transcript: LiveTranscript, cancellation: Cancellation, isShown: Bool)?
    private var nextLive: DispatchWorkItem?
    private var liveSamples = 0  // so viel Ton hatte die letzte Fassung
    /// Vorgezogene Umwandlungen, deren Frist abgelaufen ist und deren Text noch kommt – er wird auf jeden Fall geliefert
    /// (mit App: und danach dort abgeschickt).
    private var awaitingEarly: [Int: TextInsertion.Receiver?] = [:]
    private var earlyCount = 0
    /// Umwandlungen, deren Ergebnis noch aussteht – solange zeigt die Anzeige „arbeitet“ statt zu verschwinden.
    private var working = 0
    private var lastSecureNotice = Date.distantPast

    private enum Timing {
        static let holdDelay = 0.15        // so lange warten, damit ⌥L (@) & Co. kein Diktat starten
        static let tap = 0.3               // kürzer ist ein Tippen, länger ein Halten
        static let shortcutWindow = 0.6    // nur so lange bricht eine weitere Taste das Halten ab
        static let resumeWindow = 3.0
        static let resumeSlack = 0.5       // die Aufnahme startet erst kurz nach dem Drücken
        static let releaseGrace = 0.35     // so lange darf man nach dem Loslassen wieder drücken …
        static let graceAfter = 3.0        // … sofern die Aufnahme schon so lange läuft und mitten im Reden endet
        static let livePause = 0.3         // zwischen zwei Fassungen des Live-Texts, mindestens …
        static let liveRest = 2.0          // … aber so oft so lange, wie die letzte gedauert hat: Loslassen geht vor
        static let liveLimit = 1.5         // dauert schon die erste länger, bleibt es bei der Wellenform
        static let quietPause = 2.0        // ohne Live-Text nachsehen, ob ein Abschnitt fertig ist
        static let doubleTap = 0.45
        static let menuCancels = 1.5       // so kurz vor dem Öffnen des Menüs gehörte die Taste schon dem Menü
        static let mediaPauseDelay = 0.35  // erst pausieren, wenn es sicher kein Tippen ist
        static let maximum = 15.0 * 60     // Sicherheitsgrenze für eine einzelne Aufnahme
        static let takeBackWindow = 10.0 * 60  // so lange gilt „streich das“ dem vorigen Diktat
    }

    init(microphone: DictationMicrophone = Microphone(), media: MediaPause? = MediaPause(), history: HistoryStore = .shared,
         output: Output = Output()) {
        self.microphone = microphone
        self.media = media
        self.history = history
        self.output = output
        microphone.onLevel = { [overlay] level in
            DispatchQueue.main.async { overlay.model.push(level: level) }
        }
        // Der Startton erst, wenn das Mikrofon wirklich zuhört.
        microphone.onListening = { output.play(.start) }
        microphone.onFailure = { [weak self] in self?.microphoneFailed($0) }
    }

    /// Beim Start einmal anlegen, was das erste Diktat sonst aufhalten würde.
    func warmUp() {
        overlay.warmUp()
        // Die Rechtschreibprüfung muss auf dem Hauptthread entstehen – ihr erster Aufruf im Hintergrund kann hängen.
        _ = NSSpellChecker.shared
    }

    func handle(_ event: HotKeyMonitor.Event) {
        switch event {
        case .down(let time): keyDown(at: time)
        case .up(let time): keyUp(at: time)
        case .chord(let time): keyChord(at: time)
        case .escape: escape()
        case .pasteLast: pasteLast()
        case .send: send()
        case .note: break  // die Notiz gehört dem Meeting
        }
    }

    /// Bildschirm gesperrt, Ruhezustand, Benutzerwechsel: sofort aufhören zuzuhören. Was bis dahin gesagt wurde, kommt in
    /// den Verlauf und nach dem Entsperren an die Notch.
    func pauseForSystemEvent() {
        away = true
        locks += 1
        unlockCheck?.cancel()
        pendingStart?.cancel()
        if mode != .idle, !endEarly(.locked) { showPendingOrHide() }
        resumable = nil
    }

    /// Entsperrt, aufgewacht, zurückgewechselt. Beim Aufwachen steht oft erst der Sperrbildschirm da – dann geht es erst
    /// mit dem Entsperren weiter (`unlocked`).
    func resumeAfterSystemEvent(unlocked: Bool = false) {
        resume(unlocked: unlocked, checkAgain: true)
    }

    private func resume(unlocked: Bool, checkAgain: Bool) {
        guard away else { return }
        guard unlocked || !output.isAway() else {
            // Die Meldung kommt manchmal, bevor macOS den neuen Stand kennt.
            if checkAgain { schedule(&unlockCheck, after: 2) { [weak self] in self?.resume(unlocked: false, checkAgain: false) } }
            return
        }
        away = false
        unlockCheck?.cancel()
        if mode == .idle, heldResult != nil || pendingResult != nil { showPendingOrHide() }
    }

    /// Nach „Verlauf löschen“: auch den letzten Text aus dem Speicher nehmen.
    func forgetLast() {
        lastText = nil
        inserted = nil
        pendingResult = nil
        heldResult = nil
        resumable = nil
        output.polish.forget()
    }

    func shutdown() {
        if mode != .idle { _ = stopRecording() }
        media?.resumeNow()
        transcriber?.close()
        output.polish.abandon().forEach { addToHistory($0.text, original: $0.spoken) }
        history.flush()
    }

    // MARK: Tasten

    private func keyDown(at time: TimeInterval) {
        if menuIsOpen, mode == .idle {
            chordInPress = true  // auch das Loslassen zählt dann nicht als Tippen
            return
        }
        chordInPress = false
        if mode == .holding, releaseGrace != nil {
            // Nur kurz losgelassen: weiter aufnehmen, als wäre nichts gewesen.
            releaseGrace?.cancel()
            releaseGrace = nil
            dropGraceEarly()
            continueLive()
            return
        }
        pressedAt = time
        guard mode == .idle else { return }
        schedule(&pendingStart, after: Timing.holdDelay) { [weak self] in self?.startRecording(.holding) }
    }

    private func keyUp(at time: TimeInterval) {
        let held = time - pressedAt
        switch mode {
        case .handsFree:
            if held < 2 * Timing.tap, !chordInPress { finishRecording() }
        case .holding:
            if held < Timing.tap, !chordInPress {
                cancelRecording(keepOverlay: true)
                passOnReturn(sendAfterwards)
                registerTap(at: time)
            } else if Date.now.timeIntervalSince(startedAt) >= Timing.graceAfter, transcriber != nil,
                      !Segments.endsInPause(microphone.snapshot()) {
                beginReleaseGrace()
            } else {
                finishRecording()
            }
        case .idle:
            pendingStart?.cancel()
            if held < Timing.tap, !chordInPress { registerTap(at: time) }
        }
    }

    private func registerTap(at time: TimeInterval) {
        if let lastTap, time - lastTap < Timing.doubleTap {
            self.lastTap = nil
            startRecording(.handsFree)
            return
        }
        lastTap = time
        // Kommt kein zweites Tippen, die kurz aufgeblitzte Anzeige wieder einfahren.
        DispatchQueue.main.asyncAfter(deadline: .now() + Timing.doubleTap) { [weak self] in
            guard let self, self.mode == .idle, self.lastTap == time, self.overlay.isShowingRecording else { return }
            self.showPendingOrHide()
        }
    }

    /// ⌥ + andere Taste gleich zu Beginn ist ein Tastenkürzel (⌥L = @) und kein Diktat.
    /// Später, oder freihändig, darf man nebenbei tippen – z. B. ⌘⇥ zum App-Wechsel.
    private func keyChord(at time: TimeInterval) {
        chordInPress = true
        lastTap = nil
        pendingStart?.cancel()
        // Vom ersten Tippen eines Doppeltipps kann die Anzeige noch stehen.
        if mode == .idle, overlay.isShowingRecording { showPendingOrHide() }
        if mode == .holding, time - pressedAt < Timing.shortcutWindow { cancelRecording() }
    }

    /// Return: freihändig endet die Aufnahme damit wie mit einem Tippen, gehalten wie gewohnt beim Loslassen.
    private func send() {
        // Die Aufnahme ist schon vorbei (Loslassen kam zuerst an): Wird ihr Text noch umgewandelt, wird er danach
        // abgeschickt – sonst gehört das verschluckte Return der App.
        guard mode != .idle else {
            if working > 0 { lateSend = output.receiver() } else { output.pressReturn(output.receiver()) }
            return
        }
        sendAfterwards = output.receiver()
        if mode == .handsFree { finishRecording() } else { overlay.showSendHint() }
    }

    private func escape() {
        guard mode != .idle else { return }
        dropGraceEarly()
        let duration = Date.now.timeIntervalSince(startedAt)
        let incomplete = isIncomplete
        let samples = collectSamples()
        if duration >= 1 {
            resumable = (samples, duration, incomplete)
            schedule(&resumeExpiry, after: Timing.resumeWindow + Timing.resumeSlack) { [weak self] in self?.resumable = nil }
        }
        if pendingResult != nil, working == 0 {
            showPendingOrHide()
        } else if duration >= 1 {
            announce(L("Abgebrochen – innerhalb von 3 s %@ drücken, um fortzusetzen", hotKey.symbol), seconds: Timing.resumeWindow)
        } else {
            announce(L("Abgebrochen"), seconds: 1)
        }
    }

    // MARK: Aufnahme

    private func startRecording(_ newMode: Mode) {
        guard mode == .idle else { return }
        // Am Sperrbildschirm wird nicht zugehört. Vielleicht wurde aber nur das Entsperren nicht gemeldet; ein Text von
        // davor erscheint dann nach dieser Aufnahme.
        if away, output.isAway() { return }
        away = false
        // Sichere Tastatureingabe – ein Passwortfeld, aber etwa auch die gleichnamige Einstellung im Terminal:
        // nicht zuhören, nichts einfügen.
        guard !output.isSecure() else {
            if Date.now.timeIntervalSince(lastSecureNotice) > 5 {
                lastSecureNotice = .now
                overlay.showMessage(L("Sichere Tastatureingabe ist aktiv – so lange wird nicht diktiert."), seconds: 2.5)
            }
            return
        }
        guard transcriber != nil else { return overlay.showMessage(notReadyReason, seconds: 3) }
        // `resumable` bleibt stehen, bis es abläuft: ein erstes Tippen beim Doppeltipp soll es nicht verbrauchen.
        resumed = resumable
        startedAt = .now - (resumed?.duration ?? 0)
        mode = newMode
        sendAfterwards = nil
        // Erst die Anzeige, dann das Mikrofon: Wie lange das Gerät zum Starten braucht, schwankt.
        overlay.showRecording(handsFree: newMode == .handsFree, since: startedAt)
        microphone.startInBackground()
        output.polish.prepare(app: output.receiver().bundleID)
        schedule(&pendingMediaPause, after: Timing.mediaPauseDelay) { [weak self] in self?.media?.pause() }
        schedule(&recordingLimit, after: Timing.maximum) { [weak self] in self?.finishRecording() }
        awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled],
                                                     reason: "Steno nimmt auf")
        live = (LiveTranscript(), Cancellation(), output.liveText())
        continueLive()
    }

    // MARK: Live-Text

    /// Weiter mitschreiben – am Anfang und wenn nach dem Loslassen doch weitergesprochen wird.
    private func continueLive() {
        guard live != nil else { return }
        live?.cancellation = Cancellation()
        liveSamples = 0
        schedule(&nextLive, after: Timing.livePause) { [weak self] in self?.updateLive() }
    }

    /// Das Ergebnis der laufenden Fassung wird nicht mehr gebraucht. Der fertige Text wartet nicht auf sie.
    private func pauseLive() {
        nextLive?.cancel()
        live?.cancellation.cancel()
    }

    private func updateLive() {
        guard mode != .idle, let live else { return }
        guard let transcriber else {  // das Modell wechselt gerade
            return schedule(&nextLive, after: Timing.quietPause) { [weak self] in self?.updateLive() }
        }
        let samples = withResumed(microphone.snapshot())
        guard samples.count >= 8_000, samples.count - liveSamples >= 3_200 else {  // noch nichts Neues zu hören
            return schedule(&nextLive, after: Timing.livePause) { [weak self] in self?.updateLive() }
        }
        liveSamples = samples.count
        let vocabulary = output.vocabulary(), language = SpeechLanguage.current
        transcriber.preview(samples, words: vocabulary.words, language: language.whisperCode, finishedOnly: !live.isShown,
                            cancellation: live.cancellation) { [weak self] raw, duration in
            TextCleanup.queue.async {
                let text = !live.isShown ? raw : raw.map { TextCleanup.apply($0, vocabulary, language: language.whisperCode, swiss: language == .swissGerman) }
                DispatchQueue.main.async { self?.show(live: text, for: live.cancellation, after: duration) }
            }
        }
    }

    private func show(live text: String?, for cancellation: Cancellation, after duration: TimeInterval) {
        guard !cancellation.isCancelled, var current = live else { return }
        if current.transcript.text.isEmpty, duration >= Timing.liveLimit { current.isShown = false }
        if current.isShown, let text {
            current.transcript.update(text)
            overlay.model.liveText = current.transcript.text
        }
        live = current
        let pause = max(current.isShown && text != nil ? Timing.livePause : Timing.quietPause, Timing.liveRest * duration)
        schedule(&nextLive, after: pause) { [weak self] in self?.updateLive() }
    }

    // MARK: Aufnahme beenden

    private func stopRecording() -> [Float] {
        [pendingStart, pendingMediaPause, recordingLimit, releaseGrace].forEach { $0?.cancel() }
        pauseLive()
        live = nil
        transcriber?.recordingEnded()
        releaseGrace = nil
        if let awake { ProcessInfo.processInfo.endActivity(awake) }
        awake = nil
        let samples = microphone.stop()
        media?.resume()
        mode = .idle
        return samples
    }

    /// Die Aufnahme – nach einem Fortsetzen mit dem abgebrochenen Teil davor.
    private func collectSamples() -> [Float] {
        let new = stopRecording()
        defer { resumed = nil }
        return withResumed(new)
    }

    private func withResumed(_ new: [Float]) -> [Float] {
        guard let resumed else { return new }
        return resumed.samples + [Float](repeating: 0, count: 4_000) + new
    }

    /// In der laufenden Aufnahme fehlt ein Stück – auch wenn es schon vor dem Esc fehlte oder seit dem Fortsetzen noch
    /// gar kein Ton kam.
    private var isIncomplete: Bool {
        guard let resumed else { return microphone.isIncomplete }
        let sinceResuming = Date.now.timeIntervalSince(startedAt) - resumed.duration
        return resumed.incomplete || microphone.isIncomplete || (sinceResuming > 1 && microphone.snapshot().isEmpty)
    }

    // MARK: Schonfrist nach dem Loslassen

    /// Wandelt schon um, was bis hierher gesagt wurde, und hört noch kurz weiter zu.
    private func beginReleaseGrace() {
        pauseLive()
        earlyCount += 1
        let id = earlyCount
        let cancellation = Cancellation()
        graceEarly = (id, nil, nil, cancellation)
        let locks = self.locks
        graceInterruption = isIncomplete ? .microphone : nil
        let interruption = graceInterruption
        runTranscription(withResumed(microphone.snapshot()), cancellation: cancellation) { [weak self] text, original in
            guard let self else { return }
            if let send = self.awaitingEarly.removeValue(forKey: id) {  // Frist schon vorbei: jetzt liefern
                self.working = max(0, self.working - 1)
                self.deliver(text, original: original, send: send, after: self.locks == locks ? interruption : .locked)
            } else if self.graceEarly?.id == id {  // Frist läuft noch: bereithalten
                self.graceEarly?.text = text
                self.graceEarly?.original = original
            }  // sonst verworfen: weiterdiktiert oder abgebrochen
        }
        schedule(&releaseGrace, after: Timing.releaseGrace) { [weak self] in self?.endReleaseGrace(id) }
    }

    /// Die Taste kam nicht zurück: Aufnahme beenden und den vorgezogenen Text liefern.
    private func endReleaseGrace(_ id: Int) {
        releaseGrace = nil
        guard mode == .holding, let early = graceEarly, early.id == id else { return }
        graceEarly = nil
        _ = collectSamples()  // was nach dem Loslassen noch kam, gehört nicht dazu
        resumable = nil
        resumeExpiry?.cancel()
        output.play(.stop)
        if let text = early.text {
            deliver(text, original: early.original, send: sendAfterwards, after: graceInterruption)
        } else {
            awaitingEarly[id] = sendAfterwards
            working += 1
            overlay.showWorking()
        }
    }

    /// Die vorgezogene Umwandlung der laufenden Frist wird nicht mehr gebraucht.
    private func dropGraceEarly() {
        graceEarly?.cancellation.cancel()
        graceEarly = nil
    }

    private func cancelRecording(keepOverlay: Bool = false) {
        pendingStart?.cancel()
        guard mode != .idle else { return }
        dropGraceEarly()
        _ = stopRecording()
        resumed = nil
        guard !keepOverlay else { return }
        showPendingOrHide()
    }

    /// Das Mikrofon ist nicht angesprungen, Steno darf es nicht benutzen, oder es ist mittendrin ausgefallen und kein
    /// anderes sprang ein.
    private func microphoneFailed(_ error: Error) {
        guard mode != .idle else { return }
        if endEarly(.microphone) { return }
        if case Microphone.Failure.notAllowed = error {
            announce(L("Kein Mikrofonzugriff – Steno-Fenster öffnen"), seconds: 3)
        } else {
            announce(L("Mikrofon lässt sich nicht starten"))
        }
    }

    /// Beendet die Aufnahme, obwohl die Taste noch nicht losgelassen ist, und wandelt um, was bis dahin gesagt wurde.
    /// false: Das war nichts. Auch ein schon gedrücktes Return schickt den Text nicht ab – er ist womöglich nicht zu Ende.
    private func endEarly(_ reason: Interruption) -> Bool {
        if let early = graceEarly {  // die Taste war schon los: Der Text steht fest
            releaseGrace?.cancel()
            endReleaseGrace(early.id)
            return true
        }
        let samples = collectSamples()
        guard samples.count >= 4_000 else { return false }  // eine Viertelsekunde
        resumable = nil
        resumeExpiry?.cancel()
        if reason == .microphone { output.play(.stop) }
        handOver(Take(samples: samples, interruption: reason, locks: locks))
        return true
    }

    /// Ein zurückgehaltenes Ergebnis zeigen statt es liegen zu lassen; läuft noch eine Umwandlung, „arbeitet“ zeigen –
    /// deren Ergebnis würde die Anzeige sonst gleich wieder ersetzen. Bei gesperrtem Mac sähe es niemand – dann bleibt es bis zum Entsperren liegen.
    private func showPendingOrHide() {
        let waiting = away ? [] : takeWaiting()
        if !waiting.isEmpty {
            // Mit Knopf zum Kopieren: In der Zwischenablage kann inzwischen etwas anderes liegen.
            overlay.showResult(waiting.joined(separator: "\n"))
        } else if working > 0 {
            overlay.showWorking()
        } else {
            overlay.hide()
        }
    }

    /// Was darauf wartet, gezeigt zu werden, und es gilt damit als gezeigt. Läuft noch eine Umwandlung, wartet es weiter.
    private func takeWaiting() -> [String] {
        guard working == 0 else { return [] }
        defer { (pendingResult, heldResult) = (nil, nil) }
        return [pendingResult, heldResult].compactMap { $0 }
    }

    /// Erst die Meldung, danach ein Text, der noch darauf wartet, gezeigt zu werden.
    private func announce(_ message: String, seconds: Double = 2.5) {
        overlay.showMessage(message, seconds: seconds)
        guard pendingResult != nil || heldResult != nil else { return }
        schedule(&afterMessage, after: seconds) { [weak self] in
            guard let self, self.mode == .idle, self.pendingResult != nil || self.heldResult != nil else { return }
            self.showPendingOrHide()
        }
    }

    private func finishRecording() {
        guard mode != .idle else { return }
        dropGraceEarly()
        let duration = Date.now.timeIntervalSince(startedAt)
        let interruption: Interruption? = isIncomplete ? .microphone : nil
        let samples = collectSamples()
        resumable = nil
        resumeExpiry?.cancel()
        output.play(.stop)
        guard duration >= Timing.tap, samples.count >= 4_000 else {
            passOnReturn(sendAfterwards)
            return showPendingOrHide()
        }
        handOver(Take(samples: samples, send: sendAfterwards, interruption: interruption, locks: locks))
    }

    private func handOver(_ take: Take) {
        guard transcriber != nil else {
            // Das Modell wird gerade gewechselt – die Aufnahme wartet darauf.
            queuedAudio = take
            return overlay.showWorking()
        }
        transcribe(take)
    }

    private func transcribe(_ take: Take) {
        overlay.showWorking()
        working += 1
        runTranscription(take.samples) { [weak self] text, original in
            guard let self else { return }
            self.working = max(0, self.working - 1)
            self.deliver(text, original: original, send: take.send, after: self.locks == take.locks ? take.interruption : .locked)
        }
    }

    /// Sprachmodell, Wörterbuch, Diktierbefehle und Glätten, in dieser Reihenfolge; das Ergebnis kommt auf dem Hauptthread. `original`: der Wortlaut, wenn beim
    /// Diktieren etwas gestrichen wurde – ihn behält der Verlauf, falls es doch kein Befehl war.
    private func runTranscription(_ samples: [Float], cancellation: Cancellation? = nil,
                                  then: @escaping (_ text: String, _ original: String?) -> Void) {
        guard let transcriber else { return }
        let vocabulary = output.vocabulary()
        let language = SpeechLanguage.current
        let commands = output.commands()
        transcriber.transcribe(samples, words: vocabulary.words, language: language.whisperCode,
                               cancellation: cancellation) { raw in
            TextCleanup.queue.async {
                let spoken = TextCleanup.apply(raw, vocabulary, language: language.whisperCode, swiss: language == .swissGerman)
                let text = commands ? DictationCommands.apply(spoken, language: language.whisperCode) : spoken
                let strikes = text != spoken && DictationCommands.strikes(spoken, language: language.whisperCode)
                // „Streich das“ meint das vorige Diktat: Das muss so ankommen, wie es gesagt wurde – aber erst, wenn jenes eingefügt ist.
                let isRetraction = commands && DictationCommands.retraction(in: text, language: language.whisperCode) != nil
                DispatchQueue.main.async { [output = self.output] in
                    output.polish.run(text, app: output.receiver().bundleID, language: language.whisperCode, asIs: isRetraction,
                                      spoken: strikes ? spoken : nil, cancellation: cancellation) { then($0, strikes ? spoken : nil) }
                }
            }
        }
    }

    // MARK: Ergebnis

    /// Wohin der Text geht, klären die Bedienungshilfen im Hintergrund; entschieden wird erst mit ihrer Antwort.
    /// `send`: nach dem Einfügen abschicken – nur, wenn wirklich eingefügt wurde, und nur in der App, in der Return
    /// gedrückt wurde. Wer inzwischen gewechselt hat (Slack → Terminal), bekommt den Text ohne Return.
    private func deliver(_ result: String, original: String? = nil, send: TextInsertion.Receiver?, after interruption: Interruption?) {
        // Hat das Modell gar nichts zustande gebracht, ist das kein Text; und einer mit Lücke wird nicht abgeschickt.
        let isWhole = interruption == nil && !result.components(separatedBy: .whitespacesAndNewlines).contains(Segments.gap)
        let result = Segments.isOnlyGaps(result) ? "" : result
        let send = isWhole ? send ?? lateSend : nil
        lateSend = nil
        let locks = self.locks
        inspecting += 1
        output.inspect(output.autoInsert() && mayPaste(after: interruption)) { [weak self] target in
            guard let self else { return }
            self.inspecting -= 1
            self.settled = .now + 0.6  // so lange dauert das Einfügen höchstens
            // Eine hängende App lässt auf die Antwort warten – auch in der Zeit kann gesperrt worden sein.
            self.deliver(result, original: original, to: target, send: send, after: self.locks == locks ? interruption : .locked)
        }
    }

    private func deliver(_ result: String, original: String?, to target: TextInsertion.Target, send: TextInsertion.Receiver?,
                         after interruption: Interruption?, literally: Bool = false) {
        guard interruption != .locked, !away else { return hold(result, original: original) }
        if !literally, takeBack(result, original: original, at: target, send: send, after: interruption) { return }
        let recordingAgain = mode != .idle  // schon das nächste Diktat angefangen: Anzeige nicht anfassen
        // Ein zurückgehaltenes Ergebnis aus der Zeit davor gehört mit dazu – nicht aber zu einem Text mit Lücke.
        var text = result
        if !recordingAgain, interruption == nil, let pending = pendingResult {
            pendingResult = nil
            text = [pending, result].filter { !$0.isEmpty }.joined(separator: "\n")
        }
        let notice = interruption == .microphone ? L("Mikrofon ausgefallen – im Text kann etwas fehlen.") : nil
        guard !text.isEmpty else {
            // Alles gestrichen: Ein Return dazu schickte ab, was vorher im Feld stand.
            if original == nil { passOnReturn(send) }
            let message = original == nil ? L("Nichts verstanden") : L("Gestrichen")
            addToHistory(result, original: original)
            if !recordingAgain { announce(notice ?? message, seconds: notice == nil ? 1.2 : 2.5) }
            return
        }
        // „Neuer Absatz“ allein ist kein Diktat, das man wiederfinden will.
        if text.hasWords {
            lastText = text
            inserted = nil  // „Streich das“ meint jetzt diesen, auch wenn er nur gezeigt wird
        }
        // Ein zurückgehaltenes Ergebnis steht schon im Verlauf – nur das neue dazu.
        addToHistory(result, original: original)
        if target.canType, mayPaste(after: interruption) {  // nur gefragt, wenn eingefügt werden soll
            if !recordingAgain {
                if let notice {
                    announce(notice)
                } else if heldResult != nil, working == 0 {
                    overlay.hide()  // erst nach dem Einfügen: Klappt das nicht, sind beide Texte zu zeigen
                } else {
                    showPendingOrHide()
                }
            }
            // Abgeschickt wird nur, was gerade diktiert wurde – nicht ein zurückgehaltener Text allein.
            let sendHere = send.map(target.belongs(to:)) ?? false
            insert(text, at: target, send: sendHere && !result.isEmpty, missed: { [weak self] in
                self?.show(text, interrupted: interruption != nil)
            }, done: { [weak self] in
                guard let self, notice == nil, self.mode == .idle, self.heldResult != nil else { return }
                self.showPendingOrHide()
            })
        } else if let notice, !recordingAgain {
            // Meldung und Text passen nicht zugleich in die Anzeige.
            if !output.autoInsert() { output.copy(text) }
            keepForLater(text)
            announce(notice)
        } else {
            show(text, interrupted: interruption != nil)
        }
    }

    /// „Streich das“ am Anfang einer Aufnahme meint das vorige Diktat. true: Es wird versucht. Steht es nicht mehr direkt vor
    /// dem Cursor, bleibt das Feld unberührt, und was sonst noch gesagt wurde, wird wörtlich eingefügt.
    private func takeBack(_ result: String, original: String?, at target: TextInsertion.Target, send: TextInsertion.Receiver?, after interruption: Interruption?) -> Bool {
        let language = SpeechLanguage.current.whisperCode
        guard output.commands(), let spoken = DictationCommands.retraction(in: result, language: language),
              let retraction = spoken.matching(inserted?.text ?? lastText) else { return false }
        if !retraction.rest.hasWords { addToHistory("", original: original) }
        // Ein Return dazu verfällt, wenn stehen bleibt, was weg sollte. Wurde noch gar nichts diktiert, ist es ein normaler Satz.
        let sendAnyway = lastText == nil ? send : nil
        let locks = self.locks
        let failed = { [weak self] in
            guard let self else { return }
            let interruption = self.locks == locks ? interruption : .locked
            if retraction.rest.hasWords {
                return self.deliver(result, original: original, to: target, send: sendAnyway, after: interruption, literally: true)
            }
            if self.mode == .idle { self.announce(L("Hier gibt es kein Diktat zum Streichen."), seconds: 2) }
        }
        guard interruption == nil, target.canType, pendingResult == nil, heldResult == nil, let last = inserted, last.target.app == target.app,
              Date.now.timeIntervalSince(last.date) < Timing.takeBackWindow else {
            failed()
            return true
        }
        let kept = retraction.kept(of: last.text, language: language)
        output.takeBack(last.text, kept, last.target) { [weak self] done in
            guard let self else { return }
            guard done else { return failed() }
            self.inserted = kept.hasWords ? (kept, last.target, last.date) : nil
            let original = retraction.rest.hasWords ? original : nil  // sonst steht er schon im Verlauf
            if !retraction.rest.isEmpty { return self.deliver(retraction.rest, original: original, send: send, after: self.locks == locks ? nil : .locked) }
            // `lastText` bleibt: Wer aus Versehen gestrichen hat, holt sich das Diktat mit ⌃⌥V zurück.
            let struck = last.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let whole = !kept.hasWords && !struck.isEmpty && self.lastText?.hasPrefix(struck) == true
            if self.mode == .idle { self.announce(whole ? L("Gestrichen. ⌃⌥V holt es zurück.") : L("Gestrichen"), seconds: whole ? 2 : 1) }
        }
        return true
    }

    /// Ein Text mit Lücke gehört nicht in das Feld, dessen Inhalt das nächste Diktat gleich mit Return abschickt – ob es
    /// noch läuft oder schon umgewandelt wird. Gefragt wird vor und nach dem Nachsehen, wohin der Text geht.
    private func mayPaste(after interruption: Interruption?) -> Bool {
        switch interruption {
        case nil: true
        case .microphone: mode == .idle && working == 0 && queuedAudio == nil
        case .locked: false
        }
    }

    /// Vom Sperren unterbrochen: in den Verlauf und zeigen, sobald der Mac offen ist und kein Diktat läuft.
    private func hold(_ result: String, original: String?) {
        if result.hasWords {
            lastText = result
            inserted = nil
            keepForLater(result)
        }
        addToHistory(result, original: original)
        if mode == .idle { showPendingOrHide() }
    }

    private func addToHistory(_ result: String, original: String?) {
        guard result.hasWords else {
            if let original, original.hasWords { history.add(original.trimmingCharacters(in: .newlines)) }
            return
        }
        history.add(result.trimmingCharacters(in: .newlines), original: original ?? output.polish.original(of: result))
    }

    private func keepForLater(_ text: String) {
        heldResult = [heldResult, text].compactMap { $0 }.joined(separator: "\n")
    }

    /// Was nicht eingefügt wird, erscheint an der Notch – während einer Aufnahme oder Umwandlung erst danach, sonst wäre es
    /// gleich wieder ersetzt; bei gesperrtem Mac erst nach dem Entsperren. `interrupted`: Der Text darf nicht mit dem nächsten Diktat eingefügt werden.
    private func show(_ text: String, interrupted: Bool = false) {
        let text = text.trimmingCharacters(in: .newlines)
        guard !text.isEmpty else {
            if mode == .idle { showPendingOrHide() }
            return
        }
        let busy = mode != .idle || working > 0
        if away || (interrupted && busy) {
            keepForLater(text)
            if mode == .idle { showPendingOrHide() }
        } else if busy {
            // Nicht verlieren: Das nächste Ergebnis nimmt ihn mit.
            let all = [pendingResult, text].compactMap { $0 }.joined(separator: "\n")
            if !output.autoInsert() { output.copy(all) }
            pendingResult = all
            if mode == .idle { showPendingOrHide() }
        } else {
            if !output.autoInsert() { output.copy(text) }
            // Ein Text von davor ist mit zu sehen, in der Zwischenablage liegt aber nur der neue.
            let earlier = takeWaiting()
            overlay.showResult((earlier + [text]).joined(separator: "\n"), copied: !output.autoInsert() && earlier.isEmpty)
        }
    }

    /// ⌃⌥V: das letzte Diktat noch einmal, z. B. wenn es im falschen Fenster gelandet ist.
    private func pasteLast() {
        guard let text = lastText ?? history.entries.first?.text else {
            if mode == .idle { overlay.showMessage(L("Noch kein Diktat im Verlauf"), seconds: 1.5) }
            return
        }
        insertAgain(text)
    }

    /// Fügt einen früheren Text am Cursor ein, auch wenn Steno sonst nur kopieren soll. Ohne Textfeld erscheint er an der Notch.
    func insertAgain(_ text: String) {
        if away { resumeAfterSystemEvent() }  // falls das Entsperren nicht gemeldet wurde
        // Wartet genau dieser Text noch, käme er sonst ein zweites Mal.
        let forgetWaiting = { [weak self] in
            if self?.pendingResult == text { self?.pendingResult = nil }
            if self?.heldResult == text { self?.heldResult = nil }
        }
        let show = { [weak self] in
            guard let self else { return }
            forgetWaiting()
            // Eine laufende Aufnahme behält ihre Anzeige, und ihr Text wird ohne den alten eingefügt.
            if self.mode == .idle, self.working == 0 { self.overlay.showResult(text) } else { self.show(text, interrupted: true) }
        }
        output.inspect(true) { [weak self] target in
            if target.canType { self?.insert(text, at: target, missed: show, done: forgetWaiting) } else { show() }
        }
    }

    /// `missed`: Die Tastatur ist inzwischen bei einer anderen App, eingefügt wurde nichts.
    private func insert(_ text: String, at target: TextInsertion.Target, send: Bool = false, missed: @escaping () -> Void,
                        done: @escaping () -> Void = {}) {
        let app = target.app?.bundleIdentifier
        let text = DictationCommands.place(text, after: target.characterBefore, spaced: spacing.needed(before: target.characterBefore, in: app))
        inserted = nil  // bis der Text angekommen ist, gibt es nichts zu streichen
        // Gemerkt wird nur, was wirklich angekommen ist – sonst bekäme das nächste Diktat ein falsches Leerzeichen.
        output.paste(text, target, send, missed) { [weak self] sent in
            self?.spacing.inserted(in: app, sent: sent || text.last?.isNewline == true)
            self?.inserted = sent ? nil : (text, target, .now)
            done()
        }
    }

    /// Return wurde verschluckt, aber es wird nichts abgeschickt: Dann bekommt die App ihr Return doch noch.
    private func passOnReturn(_ receiver: TextInsertion.Receiver?) {
        if let receiver { output.pressReturn(receiver) }
    }

    private func schedule(_ slot: inout DispatchWorkItem?, after seconds: Double, _ action: @escaping () -> Void) {
        slot?.cancel()
        let work = DispatchWorkItem(block: action)
        slot = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }
}

/// Was das Diktat vom Mikrofon braucht.
protocol DictationMicrophone: AnyObject {
    var onLevel: ((Float) -> Void)? { get set }
    var onListening: (() -> Void)? { get set }
    var onFailure: ((Error) -> Void)? { get set }
    /// Während der laufenden Aufnahme fehlt ein Stück, weil das Gerät ausfiel.
    var isIncomplete: Bool { get }
    func startInBackground()
    func snapshot() -> [Float]
    func stop() -> [Float]
}

extension Microphone: DictationMicrophone {}

/// Was das Diktat vom Sprachmodell braucht.
protocol DictationTranscriber: AnyObject {
    func transcribe(_ samples: [Float], words: [String], language: String, cancellation: Cancellation?, completion: @escaping (String) -> Void)
    func preview(_ samples: [Float], words: [String], language: String, finishedOnly: Bool, cancellation: Cancellation,
                 completion: @escaping (String?, TimeInterval) -> Void)
    func recordingEnded()
    func close()
}

extension Transcriber: DictationTranscriber {}

extension Dictation {
    /// Ob ein Diktat ein Leerzeichen davor bekommt.
    struct Spacing {
        private var last: (date: Date, app: String?)?

        /// Ja, wenn direkt vor dem Cursor schon Text steht. Lässt sich das Zeichen nicht lesen (Terminal), zählt:
        /// gerade eben schon in dieselbe App diktiert.
        func needed(before: String?, in app: String?, now: Date = .now) -> Bool {
            if let before { return before.last.map { !$0.isWhitespace && !"([{„‚»/".contains($0) } ?? false }
            guard let last else { return false }
            return last.app == app && now.timeIntervalSince(last.date) < 120
        }

        /// Nach Return steht der Cursor am Anfang einer neuen Zeile – dort gehört kein Leerzeichen hin.
        mutating func inserted(in app: String?, sent: Bool, now: Date = .now) {
            last = sent ? nil : (now, app)
        }
    }
}

private extension String {
    /// false: nur Leerzeichen und Umbrüche.
    var hasWords: Bool { contains { !$0.isWhitespace } }
}

/// Leise Systemtöne für Start und Ende einer Aufnahme (abschaltbar).
enum Sound {
    case start, stop

    /// `play()` hält auf, bis der Ton läuft: beim ersten Mal über 200 ms, danach 10–25 ms. Die Anzeige soll
    /// darauf nicht warten.
    private static let queue = DispatchQueue(label: "steno.sound", qos: .userInitiated)

    func play() {
        guard Settings.sounds else { return }
        let name = self == .start ? "Tink" : "Pop"
        Self.queue.async {
            guard let sound = NSSound(named: name)?.copy() as? NSSound else { return }
            sound.volume = 0.3
            sound.play()
        }
    }
}
