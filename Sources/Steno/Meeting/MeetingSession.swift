import AppKit

/// Ein Meeting, das gerade aufgenommen wird: Mikrofon und Ton des Macs werden in Abschnitte geschnitten,
/// mit Whisper umgewandelt und mit Zeitstempel in die Zeitleiste gelegt.
///
/// Die Quellen liefern auf Audio-Threads, geschnitten wird auf einer eigenen Queue, alles Sichtbare ändert sich auf dem
/// Hauptthread. Der Ton wird nie gespeichert und nur so lange gehalten, bis Whisper ihn gelesen hat.
final class MeetingSession: ObservableObject {
    enum State: Equatable {
        case idle
        case running
        /// Die Quellen sind gestoppt, die letzten Abschnitte werden noch umgewandelt.
        case finishing
    }

    /// Macht aus einem Abschnitt fertigen Text. nil als Ergebnis: Das Modell wurde geschlossen, bevor er dran war.
    typealias Transcription = (_ samples: [Float], _ completion: @escaping (String?) -> Void) -> Void

    /// Die Ablage. Nur `MeetingStore` fasst Dateien an; die Tests setzen Attrappen ein.
    struct Filing {
        /// Wirft, wenn sich in der Ablage nichts anlegen lässt.
        var checkFolder: () throws -> Void = MeetingStore.checkRoot
        var makeFolder: (MeetingInfo) throws -> URL = MeetingStore.makeFolder(for:)
        var write: (MeetingFile, URL) throws -> Void = MeetingStore.write(_:to:)
        var saveImage: (NSImage, TimeInterval, URL) throws -> String = MeetingStore.saveImage(_:at:in:)
    }

    @Published private(set) var state = State.idle
    @Published private(set) var info = MeetingInfo(title: "", startedAt: .now, sources: []) { didSet { scheduleSave() } }
    @Published private(set) var entries: [MeetingEntry] = [] { didSet { scheduleSave() } }
    @Published private(set) var levels = MeetingLevels()
    /// Eine Meldung für die Oberfläche, etwa wenn während des Meetings eine Quelle ausfällt.
    @Published private(set) var problem: String?
    /// Die Quellen starten gerade im Hintergrund – das Mikrofon braucht dafür einen Moment.
    @Published private(set) var isStarting = false
    /// Warum der letzte Start scheiterte; bleibt stehen, bis erneut gestartet wird oder die Seite es zurücksetzt.
    @Published var startError: String?

    /// Ordner des laufenden oder zuletzt beendeten Meetings.
    private(set) var folder: URL?
    /// Das geladene Sprachmodell; AppDelegate setzt es, so wie es `Dictation` bekommt.
    var transcriber: Transcriber? {
        didSet { transcription = transcriber.map(Self.transcription) }
    }
    /// nil während eines Modellwechsels – so lange warten die Abschnitte. Die Tests setzen hier eine Attrappe ein.
    var transcription: Transcription? {
        didSet {
            generation += 1
            if transcription != nil { dismiss(Self.noModel) }
            let held = waiting
            waiting = []
            held.forEach(send)
        }
    }

    private let microphone: AudioSource
    private let systemAudio: AudioSource
    private let filing: Filing
    /// Unterscheidet die Stimmen im Ton des Macs; nil, wenn das nicht gewünscht ist oder das Modell dafür fehlt.
    private let makeTracker: () -> VoiceTracking?
    private let work = DispatchQueue(label: "steno.meeting", qos: .userInitiated)
    /// Eigene Queue, denn das Modell braucht bis zu ein paar Sekunden zum Laden und danach je Abschnitt einen Moment.
    private let listening = DispatchQueue(label: "steno.meeting.voices", qos: .utility)
    private let storage = DispatchQueue(label: "steno.meeting.storage", qos: .utility)

    private var sources: [Speaker: AudioSource] = [:]
    /// Die Uhr beim Start; gesetzt, bevor eine Quelle läuft.
    private var origin: TimeInterval = 0
    private var waiting: [Piece] = []
    /// Abschnitte bei Whisper und Bilder, die gerade gespeichert werden.
    private var pending = 0
    /// Sekunden Ton, die bei Whisper liegen.
    private var backlog: TimeInterval = 0
    /// Zählt die Modellwechsel.
    private var generation = 0
    /// Nach `stop`: Es kommt kein Abschnitt mehr dazu.
    private var flushed = false
    private var asleep = false
    private var saveWork: DispatchWorkItem?
    /// Beendet ein Meeting, das zu lange auf ein Modell wartet.
    private var giveUp: DispatchWorkItem?
    /// Quellen, die gerade im Hintergrund (neu) starten.
    private var launching: Set<Speaker> = []
    private var observers: [NSObjectProtocol] = []
    private var watchdog: Timer?
    private var activity: NSObjectProtocol?
    private var roster = VoiceRoster()
    /// Der Stand vor der letzten Änderung an den Personen.
    @Published private var beforeEdit: (file: MeetingFile, roster: VoiceRoster)?
    // Nur auf `listening`:
    private var tracker: VoiceTracking?
    // Nur auf `work`:
    private var tracks: [Speaker: Track] = [:]
    private var dictating = false
    private var latest = MeetingLevels()
    private var nextLevels: TimeInterval = 0
    // Nur auf `storage`:
    private var lastImage: Int?

    /// Wie lange das Beenden auf ein Modell wartet, etwa während eines Wechsels. Die Tests kürzen das.
    var modelGrace: TimeInterval = 30

    /// Vorschaubilder und Tests geben einen fertigen Zustand vor, Tests auch Attrappen für Tonquellen und Ablage.
    /// `folder` nur für Vorschaubilder: Von dort zeigt die Zeitleiste die Bilder.
    init(state: State = .idle, info: MeetingInfo = MeetingInfo(title: "", startedAt: .now, sources: []),
         entries: [MeetingEntry] = [], levels: MeetingLevels = MeetingLevels(), folder: URL? = nil,
         microphone: AudioSource = Microphone(),
         systemAudio: AudioSource = SystemAudio(), filing: Filing = Filing(),
         makeTracker: @escaping () -> VoiceTracking? = { SpeakerModelStore.shared.makeTracker() }) {
        self.state = state
        self.info = info
        self.entries = entries
        self.levels = levels
        self.folder = folder
        self.microphone = microphone
        self.systemAudio = systemAudio
        self.filing = filing
        self.makeTracker = makeTracker
        origin = Self.clock() - Date.now.timeIntervalSince(info.startedAt)  // eine Notiz in der Vorschau passt zur Startzeit
        hook(microphone, as: .you)
        hook(systemAudio, as: .others)
    }

    /// Beginnt ein Meeting. Die Quellen starten im Hintergrund, denn das Mikrofon blockiert beim Anlaufen.
    /// `done` kommt auf dem Hauptthread, mit dem Fehler, wenn Modell, Freigabe oder Ordner fehlen; der Fehler steht dann auch in `startError`. Ein weiterer Aufruf, solange noch gestartet wird,
    /// bleibt ohne Wirkung und ohne Antwort.
    func start(title: String, sources wanted: MeetingSources, done: @escaping (Error?) -> Void) {
        guard !isStarting else { return }
        startError = nil
        let done = { [weak self] (error: Error?) in
            self?.startError = error?.localizedDescription
            done(error)
        }
        guard state == .idle else { return done(MeetingError.alreadyRunning) }
        guard transcription != nil else { return done(MeetingError.noModel) }
        guard !wanted.isEmpty else { return done(MeetingError.noSource) }
        var chosen: [Speaker: AudioSource] = [:]
        if wanted.contains(.microphone) {
            if let microphone = microphone as? Microphone {
                guard Microphone.authorized else { return done(MeetingError.microphoneDenied) }
                microphone.accumulates = false  // ein Meeting dauert Stunden; der Ton geht stückweise weiter
            }
            chosen[.you] = microphone
        }
        if wanted.contains(.systemAudio) { chosen[.others] = systemAudio }
        if saveWork != nil { save() }  // eine Änderung am vorigen Meeting gehört noch in dessen Ordner

        let info = MeetingInfo(title: title, startedAt: .now, sources: wanted)
        origin = Self.clock()
        isStarting = true
        DispatchQueue.global(qos: .userInitiated).async { [filing] in
            var started: [AudioSource] = []
            let result = Result {
                for (speaker, source) in chosen {
                    // Fehlt die Freigabe, sagt die Quelle es selbst; mit dem Fehler von Core Audio kann niemand etwas anfangen.
                    do { try source.start() } catch { throw error as? MeetingError ?? MeetingError.unavailable(speaker) }
                    started.append(source)
                }
                // Erst jetzt: Scheitert eine Quelle, bleibt kein leerer Ordner zurück.
                return try filing.makeFolder(info)
            }
            if case .failure = result { started.forEach { $0.stopCapture() } }
            DispatchQueue.main.async {
                self.isStarting = false
                do {
                    self.begin(info, sources: chosen, in: try result.get())
                    done(nil)
                } catch {
                    done(error)
                }
            }
        }
    }

    /// Die Quellen laufen, der Ordner steht. Erst ab hier zählt ihr Ton – was beim Anlaufen kam, gehört noch zu
    /// keinem Meeting.
    private func begin(_ info: MeetingInfo, sources chosen: [Speaker: AudioSource], in folder: URL) {
        let now = elapsed
        roster = VoiceRoster()
        beforeEdit = nil
        if chosen[.others] != nil { listen(in: folder) }
        work.sync {
            // Der Wächter misst ab jetzt, nicht ab dem Klick – das Anlaufen ist kein Aussetzer.
            tracks = chosen.mapValues { _ in Track(lastBuffer: now) }
            latest = MeetingLevels()
            nextLevels = 0
        }
        self.folder = folder
        sources = chosen
        self.info = info
        entries = []
        problem = nil
        levels = MeetingLevels()
        backlog = 0
        asleep = false
        giveUp?.cancel()
        giveUp = nil
        state = .running
        checkPermission()
        storage.async { self.lastImage = nil }
        save()
        observe()
        // Auch wenn niemand den Mac anfasst, soll er während des Meetings nicht einschlafen.
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Steno schreibt ein Meeting mit")
    }

    /// Das Modell lädt, während der erste Ton schon ankommt; er wartet so lange auf derselben Queue.
    private func listen(in folder: URL) {
        listening.async {
            self.tracker = self.makeTracker()
            guard self.tracker != nil else { return }
            DispatchQueue.main.async {
                if self.folder == folder, self.info.people == nil { self.info.people = [] }
            }
        }
    }

    func stop() {
        guard state == .running else { return }
        state = .finishing
        info.duration = elapsed
        stopObserving()
        sources.values.forEach { $0.stopCapture() }
        sources = [:]
        work.async {
            self.flushTracks()
            self.tracks = [:]
            DispatchQueue.main.async { self.levels = MeetingLevels() }
            self.listening.async {
                self.tracker = nil  // mit ihm verschwindet alles, was über die Stimmen bekannt war
                DispatchQueue.main.async {
                    self.flushed = true
                    self.finishIfDone()
                }
            }
        }
    }

    /// Beim Beenden der App: Meeting beenden und begrenzt warten, bis die letzten Abschnitte umgewandelt sind.
    /// Was dann noch fehlt, fehlt – gespeichert wird trotzdem.
    func shutdown(waitingAtMost seconds: TimeInterval = 5) {
        stop()
        let deadline = Date.now.addingTimeInterval(seconds)
        while state == .finishing, Date.now < deadline { RunLoop.main.run(until: .now + 0.05) }
        // Sonst sähe das Protokoll vollständig aus, obwohl das Ende fehlt.
        if state == .finishing {
            entries.insertSorted(MeetingEntry(offset: info.duration, kind: .note(Self.cutShort)))
        }
        // Auch eine Änderung nach dem Ende, deren Speichern noch aussteht, darf nicht verloren gehen.
        guard saveWork != nil || state == .finishing else { return }
        save()
        storage.sync {}
    }

    /// Text leer: Markierung. Beginnt er mit „!“: Aufgabe. Sonst Notiz.
    func addNote(_ text: String) {
        guard state == .running else { return }
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let kind: MeetingEntry.Kind
        if text.isEmpty || text == "!" {  // ein „!“ ohne Text wäre eine leere Aufgabe
            kind = .mark
        } else if text.hasPrefix("!") {
            kind = .task(text.dropFirst().trimmingCharacters(in: .whitespaces))
        } else {
            kind = .note(text)
        }
        entries.insertSorted(MeetingEntry(offset: elapsed, kind: kind))
    }

    /// Ein Screenshot aus der Zwischenablage; er wird als PNG im Bilderordner abgelegt.
    /// `completion` meldet auf dem Main-Thread, ob eine neue Datei entstand – Doppelte und Fehler zählen nicht.
    func addImage(_ image: NSImage, completion: ((Bool) -> Void)? = nil) {
        guard state == .running, let folder else { completion?(false); return }
        let offset = elapsed
        pending += 1
        storage.async {
            let name = self.store(image, at: offset, in: folder)
            DispatchQueue.main.async {
                self.pending -= 1
                if let name { self.entries.insertSorted(MeetingEntry(offset: offset, kind: .image(name))) }
                self.finishIfDone()
                completion?(name != nil)
            }
        }
    }

    func remove(_ entry: MeetingEntry) {
        var file = MeetingFile(info: info, entries: entries)
        roster.remove(entry.id, from: &file)
        take(file)
    }

    func rename(others name: String) {
        info.othersName = name
        beforeEdit = nil  // sonst nähme „Rückgängig“ auch diesen Namen zurück
    }

    func editPeople(_ change: PeopleChange) {
        let old = MeetingFile(info: info, entries: entries)
        var new = old, changed = roster
        changed.apply(change, to: &new)
        guard new != old else { return }
        beforeEdit = (old, roster)
        roster = changed
        take(new)
    }

    /// Nimmt die letzte Änderung an den Personen zurück; nil, wenn es keine gibt. Was inzwischen gesagt wurde, bleibt.
    var undoPeople: (() -> Void)? {
        guard let beforeEdit else { return nil }
        return {
            var file = MeetingFile(info: self.info, entries: self.entries)
            self.roster.restore(beforeEdit.roster, beforeEdit.file, in: &file)
            self.beforeEdit = nil
            self.take(file)
        }
    }

    private func take(_ file: MeetingFile) {
        if file.info != info { info = file.info }
        if file.entries != entries { entries = file.entries }
        // Nach dem Ende gleich speichern: Womöglich ist das Protokoll schon zum Nachlesen offen.
        if state == .idle { save() }
    }

    func setParticipants(_ text: String) { info.participants = text }

    // MARK: Ton

    private func hook(_ source: AudioSource, as speaker: Speaker) {
        source.onSamples = { [weak self] samples in
            guard let self else { return }
            let time = self.elapsed  // beim Liefern gemessen, nicht erst, wenn die Queue dazu kommt
            self.work.async { self.receive(samples, at: time, from: speaker) }
        }
        source.onLevel = { [weak self] level in
            guard let self else { return }
            let time = self.elapsed
            self.work.async { self.show(level, at: time, from: speaker) }
        }
    }

    /// Während eines Diktats gehört das Mikrofon dem Diktat: Was man dann spricht – etwa eine Antwort in einem anderen
    /// Chat oder eine diktierte Notiz –, kommt nicht ins Protokoll. Was davor gesagt wurde, geht gleich zu Whisper.
    func setDictating(_ on: Bool) {
        work.async {
            self.dictating = on
            guard on, let tail = self.tracks[.you]?.flush() else { return }
            self.deliver([tail], from: .you)
        }
    }

    /// Auf `work`.
    private func receive(_ samples: [Float], at time: TimeInterval, from speaker: Speaker) {
        guard let track = tracks[speaker] else { return }
        if speaker == .you, dictating {
            track.lastBuffer = time  // das Mikrofon läuft – der Wächter soll es nicht neu starten
            return
        }
        if track.stalls > 0 { DispatchQueue.main.async { self.dismiss(Self.failure(of: speaker)) } }
        deliver(track.append(samples, at: time), hearing: samples, from: speaker)
    }

    /// Auf `work`: Abschnitte auf den Weg zu Whisper bringen. Was die Anderen sagen, wird vorher nach Stimmen geteilt;
    /// `samples` ist deren neuer Ton.
    private func deliver(_ cuts: [Track.Cut], hearing samples: [Float] = [], from speaker: Speaker) {
        guard speaker == .others else {
            if !cuts.isEmpty { DispatchQueue.main.async { cuts.forEach { self.send(Piece(speaker: speaker, chunk: $0.chunk)) } } }
            return
        }
        listening.async {
            self.tracker?.append(samples)
            let pieces = cuts.flatMap { cut in
                (self.tracker?.split(cut.chunk, from: cut.start) ?? [(cut.chunk, nil)])
                    .map { Piece(speaker: speaker, chunk: $0.chunk, voice: $0.voice) }
            }
            if !pieces.isEmpty { DispatchQueue.main.async { pieces.forEach(self.send) } }
        }
    }

    /// Auf `work`. Höchstens 15-mal in der Sekunde, denn jede Änderung zeichnet die Seite neu.
    private func show(_ level: Float, at time: TimeInterval, from speaker: Speaker) {
        guard tracks[speaker] != nil else { return }
        if speaker == .you { latest.you = level } else { latest.others = level }
        guard time >= nextLevels else { return }
        nextLevels = time + 1.0 / 15
        let levels = latest
        DispatchQueue.main.async { self.levels = levels }
    }

    /// Auf `work`: die angefangenen Abschnitte aller Quellen abschließen.
    private func flushTracks() {
        for (speaker, track) in tracks { deliver([track.flush()].compactMap { $0 }, from: speaker) }
    }

    // MARK: Umwandeln

    /// Wie beim Diktat: das Wörterbuch als Hinweis für das Modell, danach die Nachbearbeitung. Diktate gehen vor.
    static func transcription(_ transcriber: Transcriber) -> Transcription {
        { samples, completion in
            let vocabulary = DictionaryStore.shared.vocabulary
            let language = SpeechLanguage.current
            transcriber.transcribeBackground(samples, words: vocabulary.words, language: language.whisperCode) { raw in
                TextCleanup.queue.async {
                    completion(raw.map { Segments.isOnlyGaps($0) ? "" : TextCleanup.apply($0, vocabulary, language: language.whisperCode, swiss: language == .swissGerman) })
                }
            }
        }
    }

    private func send(_ piece: Piece) {
        guard let transcription else { return hold(piece) }
        var piece = piece
        piece.generation = generation
        pending += 1
        backlog += piece.chunk.duration
        // Kommt Whisper nicht mit, bleibt alles liegen, bis es dran ist – nur Bescheid sagen.
        if backlog > 90 { report(Self.behind) }
        transcription(piece.chunk.samples) { [weak self] text in
            DispatchQueue.main.async { self?.transcribed(piece, text) }
        }
    }

    private func transcribed(_ piece: Piece, _ text: String?) {
        pending -= 1
        backlog -= piece.chunk.duration
        if backlog < 30 { dismiss(Self.behind) }
        if let text {
            if !text.isEmpty {
                let entry = entries.addSpeech(text, by: piece.speaker, person: person(for: piece.voice), at: piece.chunk.offset)
                roster.note(piece.voice, in: entry)
            }
        } else if piece.generation == generation {
            hold(piece)  // dieses Modell ist geschlossen: aufs nächste warten
        } else {
            send(piece)  // das Modell wurde gewechselt, bevor der Abschnitt dran war
        }
        finishIfDone()
    }

    private func person(for voice: Int?) -> Int? {
        var changed = info
        let person = roster.person(for: voice, in: &changed)
        if changed != info { info = changed }
        return person
    }

    /// Kommt lange kein Modell, gehen die ältesten Abschnitte verloren, statt den Speicher zu füllen.
    private func hold(_ piece: Piece) {
        waiting.append(piece)
        while waiting.reduce(0, { $0 + $1.chunk.duration }) > 300 {
            waiting.removeFirst()
            report(Self.noModel)
        }
    }

    private static var behind: String { L("Die Umwandlung kommt nicht hinterher – der Text folgt etwas später.") }
    private static var noModel: String { L("Kein Sprachmodell geladen – ein Teil des Meetings fehlt.") }
    private static var cutShort: String { L("Steno wurde beendet, bevor das Ende des Meetings aufgeschrieben war.") }

    private func finishIfDone() {
        guard state == .finishing, flushed, pending == 0 else { return }
        guard waiting.isEmpty else { return awaitModel() }
        giveUp?.cancel()
        giveUp = nil
        flushed = false
        save()
        storage.async {
            DispatchQueue.main.async {
                self.state = .idle
                if let activity = self.activity { ProcessInfo.processInfo.endActivity(activity) }
                self.activity = nil
            }
        }
    }

    /// Beenden wartet auf ein Modell, aber nicht ewig: Lädt keins mehr, fehlt der Rest, und ein neues Meeting lässt
    /// sich wieder starten. Die Meetings-Seite zeigt danach, dass etwas fehlt.
    private func awaitModel() {
        guard giveUp == nil else { return }
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.giveUp = nil
            guard self.state == .finishing, !self.waiting.isEmpty else { return }
            self.waiting = []
            self.report(Self.noModel)
            self.startError = Self.noModel
            self.finishIfDone()
        }
        giveUp = item
        DispatchQueue.main.asyncAfter(deadline: .now() + modelGrace, execute: item)
    }

    // MARK: Meldungen

    /// Wichtigeres verdrängt Unwichtigeres, nie umgekehrt – sonst wechselten sich die Meldungen alle zwei Sekunden ab.
    private func report(_ message: String?) {
        guard let message, problem != message else { return }
        if let problem, Self.rank(problem) > Self.rank(message) { return }
        problem = message
    }

    /// Nimmt nur diese Meldung zurück, keine andere.
    private func dismiss(_ message: String?) {
        if let message, problem == message { problem = nil }
    }

    /// Speichern vor fehlendem Modell vor ausgefallener Quelle vor fehlender Freigabe vor Rückstand.
    private static func rank(_ message: String) -> Int {
        switch message {
        case behind: return 0
        case MeetingError.systemAudioDenied.errorDescription: return 1
        case failure(of: .you), failure(of: .others): return 2
        case noModel: return 3
        default: return 4
        }
    }

    private static func unsaved(_ folder: URL) -> String? {
        MeetingError.folderUnavailable(folder.lastPathComponent).errorDescription
    }

    // MARK: Speichern

    /// Spätestens 1,5 s nach einer Änderung steht sie in meeting.json – so bleibt auch nach einem Absturz ein brauchbares
    /// Protokoll, ohne bei jedem Wort zu schreiben.
    private func scheduleSave() {
        guard folder != nil, saveWork == nil else { return }
        let item = DispatchWorkItem { [weak self] in self?.save() }
        saveWork = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: item)
    }

    private func save() {
        saveWork?.cancel()
        saveWork = nil
        guard let folder else { return }
        var file = MeetingFile(info: info, entries: entries)
        if state == .running { file.info.duration = elapsed }
        storage.async { self.write(file, to: folder) }
    }

    /// Auf `storage`.
    private func write(_ file: MeetingFile, to folder: URL) {
        let saved = (try? filing.write(file, folder)) != nil
        DispatchQueue.main.async {
            guard folder == self.folder else { return }  // inzwischen läuft ein anderes Meeting
            let message = Self.unsaved(folder)
            if saved {
                self.dismiss(message)
                if self.startError == message { self.startError = nil }
            } else {
                self.report(message)
                // Nach dem Ende sähe die Meldung sonst niemand; die Meetings-Seite zeigt `startError`.
                if self.state != .running { self.startError = message }
            }
        }
    }

    /// Auf `storage`. Die Zwischenablage meldet dasselbe Bild gern mehrmals; gleicht es dem letzten, wird es nicht
    /// noch einmal gespeichert.
    private func store(_ image: NSImage, at offset: TimeInterval, in folder: URL) -> String? {
        var hasher = Hasher()
        image.tiffRepresentation?.withUnsafeBytes { hasher.combine(bytes: $0) }  // `Data` selbst hasht nur 80 Bytes
        let hash = hasher.finalize()
        guard hash != lastImage else { return nil }
        do {
            let name = try filing.saveImage(image, offset, folder)
            lastImage = hash
            return name
        } catch {
            DispatchQueue.main.async { self.report(Self.unsaved(folder)) }
            return nil
        }
    }

    // MARK: Ruhezustand und Ausfälle

    private func observe() {
        let center = NSWorkspace.shared.notificationCenter
        observers = [
            center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                self?.pauseForSleep()
            },
            center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                self?.resumeAfterWake()
            },
        ]
        watchdog = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.checkSources() }
    }

    private func stopObserving() {
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        observers = []
        watchdog?.invalidate()
        watchdog = nil
    }

    /// Im Ruhezustand kommt ohnehin kein Ton: Quellen anhalten und umwandeln, was bis dahin gesagt wurde.
    private func pauseForSleep() {
        guard state == .running, !asleep else { return }
        asleep = true
        sources.values.forEach { $0.stopCapture() }
        work.async { self.flushTracks() }
    }

    private func resumeAfterWake() {
        guard state == .running, asleep else { return }
        asleep = false
        let now = elapsed
        work.async { self.tracks.values.forEach { $0.lastBuffer = now } }  // Zeit zum Anlaufen
        sources.keys.forEach { launch($0, restart: false, repeated: false) }
    }

    /// Liefert eine Quelle fünf Sekunden lang nichts – etwa weil ein anderes Mikrofon angesteckt wurde –, wird sie neu
    /// gestartet, notfalls immer wieder. Die andere läuft derweil weiter; die Meldung verschwindet, sobald wieder Ton kommt.
    private func checkSources() {
        guard !asleep else { return }
        checkPermission()
        let now = elapsed
        work.async {
            let stalled = self.tracks.filter { now - $0.value.lastBuffer > 5 }
            guard !stalled.isEmpty else { return }
            for (speaker, track) in stalled {
                track.lastBuffer = now  // nächster Versuch frühestens in fünf Sekunden
                track.stalls += 1
                if speaker == .you { self.latest.you = 0 } else { self.latest.others = 0 }
            }
            let levels = self.latest
            let repeated = stalled.mapValues { $0.stalls > 1 }
            DispatchQueue.main.async {
                guard self.state == .running, !self.asleep else { return }
                self.levels = levels
                repeated.forEach { self.launch($0.key, restart: true, repeated: $0.value) }
            }
        }
    }

    /// Ohne Freigabe liefert der Ton des Macs nur Stille – das fiele sonst niemandem auf. Die Meldung verschwindet,
    /// sobald macOS die Freigabe erteilt.
    private func checkPermission() {
        let hint = MeetingError.systemAudioDenied.errorDescription
        if sources.values.contains(where: \.lacksPermission) { report(hint) } else { dismiss(hint) }
    }

    /// Startet eine Quelle im Hintergrund: Das Mikrofon blockiert beim Anlaufen, bei einem toten Gerät sonst alle fünf
    /// Sekunden die ganze App. Je Quelle läuft höchstens ein Start. `repeated`: Der letzte Neustart hat nichts
    /// gebracht – dann Bescheid sagen und es weiter versuchen.
    private func launch(_ speaker: Speaker, restart: Bool, repeated: Bool) {
        guard let source = sources[speaker], !launching.contains(speaker) else { return }
        launching.insert(speaker)
        DispatchQueue.global(qos: .userInitiated).async {
            if restart { source.stopCapture() }
            let started = (try? source.start()) != nil
            DispatchQueue.main.async {
                self.launching.remove(speaker)
                // Inzwischen beendet oder eingeschlafen: Was eben angelaufen ist, gleich wieder anhalten.
                guard self.state == .running, !self.asleep, self.sources[speaker] === source else {
                    if started { source.stopCapture() }
                    return
                }
                if !started || repeated { self.report(Self.failure(of: speaker)) }
            }
        }
    }

    private static func failure(of speaker: Speaker) -> String {
        speaker == .you ? L("Das Mikrofon liefert gerade keinen Ton.") : L("Vom Mac-Ton kommt gerade nichts an.")
    }

    /// Sekunden seit Beginn des Meetings.
    private var elapsed: TimeInterval { Self.clock() - origin }

    /// Läuft auch im Ruhezustand weiter und springt nicht, wenn jemand die Uhrzeit stellt – anders als `Date`.
    private static func clock() -> TimeInterval {
        Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9
    }

    /// Ein Abschnitt auf dem Weg zu Whisper.
    private struct Piece {
        let speaker: Speaker
        let chunk: Chunker.Chunk
        /// Wessen Stimme das war, siehe `VoiceActivity`; nil, wenn das unsicher ist oder niemand unterschieden wird.
        var voice: Int?
        var generation = 0  // mit welchem Modell er losgeschickt wurde
    }

    /// Was je Quelle auf `work` mitläuft.
    private final class Track {
        var lastBuffer: TimeInterval
        var stalls = 0  // Neustarts seit dem letzten Puffer
        private var chunker: Chunker?
        private var heard = 0     // alle Samples dieser Quelle, ohne die Lücken
        private var anchor = 0    // davon das erste des laufenden `chunker` …
        private var begin: TimeInterval = 0  // … und wo es auf der gemeinsamen Uhr liegt

        /// Ein Abschnitt, und der wievielte Sample der Quelle sein erster ist.
        struct Cut {
            let chunk: Chunker.Chunk
            let start: Int
        }

        init(lastBuffer: TimeInterval) { self.lastBuffer = lastBuffer }

        /// Der erste Puffer legt fest, wo der Ton auf der gemeinsamen Uhr liegt – ebenso jeder nach einer Lücke im
        /// Strom (Ruhezustand, Neustart der Quelle).
        func append(_ samples: [Float], at time: TimeInterval) -> [Cut] {
            lastBuffer = time
            stalls = 0
            let first = time - Double(samples.count) / Chunker.sampleRate
            var cuts: [Cut] = []
            if chunker == nil || first - chunker!.position > 1 {
                if let tail = flush() { cuts.append(tail) }
                begin = max(0, first)
                anchor = heard
                chunker = Chunker(offset: begin)
            }
            heard += samples.count
            return cuts + chunker!.append(samples).map(cut)
        }

        func flush() -> Cut? {
            defer { chunker = nil }
            return chunker?.flush().map(cut)
        }

        private func cut(_ chunk: Chunker.Chunk) -> Cut {
            Cut(chunk: chunk, start: anchor + Int(((chunk.offset - begin) * Chunker.sampleRate).rounded()))
        }
    }
}

extension Array where Element == MeetingEntry {
    /// Die Zeitleiste bleibt nach der Zeit sortiert; bei gleicher Zeit kommt das Neue dahinter.
    mutating func insertSorted(_ entry: MeetingEntry) {
        insert(entry, at: firstIndex { $0.offset > entry.offset } ?? endIndex)
    }

    /// Gesprochenes einsortieren – die Abschnitte beider Quellen werden nicht in ihrer Reihenfolge fertig.
    /// Ohne Kopfhörer hört das Mikrofon die anderen mit: Deckt sich ein eigener Beitrag fast mit einem der anderen aus
    /// denselben Sekunden, ist er deren Echo und fällt weg, egal welcher zuerst fertig wird.
    @discardableResult
    mutating func addSpeech(_ text: String, by speaker: Speaker, person: Int? = nil, at offset: TimeInterval) -> MeetingEntry.ID {
        let entry = MeetingEntry(offset: offset, kind: .speech(speaker, text), person: person)
        if speaker == .you {
            if !isEcho(entry) { insertSorted(entry) }
        } else {
            insertSorted(entry)
            let theirs = self
            removeAll { abs($0.offset - offset) <= 35 && theirs.isEcho($0) }
        }
        return entry.id
    }

    /// Kurze Antworten („Ja, genau.“) sagen oft beide – die gelten nie als Echo. Das Mikrofon hört in einem Stück, was bei
    /// den Anderen nach Stimmen geteilt ist; verglichen wird deshalb auch mit mehreren Abschnitten hintereinander.
    private func isEcho(_ yours: MeetingEntry) -> Bool {
        guard case .speech(.you, let mine) = yours.kind else { return false }
        func words(_ text: String) -> [Substring] { TextCleanup.fold(text).split { !$0.isLetter && !$0.isNumber } }
        let spoken = words(mine)
        guard spoken.count >= 4 else { return false }
        let said = spoken.joined(separator: " ")
        let theirs = compactMap { entry -> (offset: TimeInterval, text: String)? in
            guard case .speech(.others, let text) = entry.kind, abs(entry.offset - yours.offset) <= 35 else { return nil }
            return (entry.offset, words(text).joined(separator: " "))
        }
        for start in theirs.indices where abs(theirs[start].offset - yours.offset) <= 15 {
            var heard = ""
            for next in theirs[start...] where next.offset - theirs[start].offset <= 20 {
                heard += heard.isEmpty ? next.text : " " + next.text
                // Bei zu verschiedener Länge kann es nicht passen; das spart das teure Vergleichen.
                if Double(heard.count) * 0.8 > Double(said.count) { break }
                if Double(heard.count) >= Double(said.count) * 0.8, TextCleanup.similarity(said, heard) >= 0.8 { return true }
            }
        }
        return false
    }
}
