import Foundation
import UniformTypeIdentifiers

/// Macht aus fertigen Aufnahmen – Sprachmemos, gespeicherte Teams-Besprechungen – Protokolle wie aus einem Meeting:
/// an Sprechpausen geschnitten, mit Zeitstempel, als Ordner in derselben Ablage.
///
/// Die Datei wird nur gelesen, nicht verändert und nicht kopiert. Den Ordner gibt es erst, wenn das Protokoll fertig ist –
/// wer abbricht, behält nichts Halbes. Alles Sichtbare ändert sich auf dem Hauptthread; von dort auch aufrufen.
final class RecordingImport: ObservableObject {
    struct Progress: Equatable {
        /// Dateiname ohne Endung.
        var name: String
        /// 0…1
        var fraction: Double = 0
        /// So viele Aufnahmen warten noch dahinter.
        var remaining = 0
        /// Es ist gerade kein Sprachmodell geladen; danach geht es von selbst weiter.
        var waitsForModel = false

        var percent: Int { Int(fraction * 100) }
    }

    struct Outcome: Identifiable {
        let id = UUID()
        let name: String
        let result: Result<MeetingLibrary.Item, Error>
        /// Die Datei ließ sich nur bis zu einer Stelle lesen; das Protokoll hört dort auf.
        var incomplete = false
    }

    /// Dieselben Arten stehen in der Info.plist, damit sie sich auf das App-Symbol ziehen lassen.
    static let types: [UTType] = [.audio, .movie]

    /// nil, wenn nichts umgewandelt wird.
    @Published private(set) var progress: Progress?
    /// Was seit dem letzten Start fertig wurde oder scheiterte, in der Reihenfolge der Dateien.
    @Published private(set) var outcomes: [Outcome] = []
    /// Eine Aufnahme ist fertig oder gescheitert.
    var onOutcome: ((Outcome) -> Void)?
    /// nil während eines Modellwechsels – so lange wartet die Umwandlung.
    var transcription: MeetingSession.Transcription?

    private let filing: MeetingSession.Filing
    /// Was nach der laufenden Aufnahme noch drankommt.
    @Published private(set) var waiting: [URL] = [] { didSet { progress?.remaining = waiting.count } }
    /// Die Datei zu `progress`.
    private(set) var current: URL?
    private var task: Task<Void, Never>?
    /// Eine lange Aufnahme soll auch dann fertig werden, wenn niemand den Mac anfasst.
    private var activity: NSObjectProtocol?
    /// Wie oft nach einem neuen Modell gesehen wird. Die Tests kürzen das.
    var modelInterval: TimeInterval = 0.3
    /// Unterscheidet die Stimmen; nil, wenn das nicht gewünscht ist oder das Modell dafür fehlt. Die Tests setzen eine Attrappe ein.
    var makeTracker: () -> VoiceTracking? = { SpeakerModelStore.shared.makeTracker() }

    /// Vorschaubilder geben einen fertigen Zustand vor.
    init(filing: MeetingSession.Filing = MeetingSession.Filing(), progress: Progress? = nil, waiting: [URL] = [],
         outcomes: [Outcome] = []) {
        self.filing = filing
        self.progress = progress
        self.waiting = waiting
        self.outcomes = outcomes
        if let progress { current = URL(fileURLWithPath: "/\(progress.name)") }
    }

    /// Stellt Aufnahmen hinten an. Dieselbe Datei zweimal, etwa doppelt abgelegt, ergibt nur ein Protokoll.
    func add(_ files: [URL]) {
        for file in files.map(\.standardizedFileURL) where file != current && !waiting.contains(file) { waiting.append(file) }
        guard task == nil, !waiting.isEmpty else { return }
        outcomes = []
        start()
    }

    private func start() {
        task = Task { @MainActor [weak self] in await self?.work() }
    }

    /// Nimmt eine einzelne Aufnahme heraus, wartend oder in Arbeit. Die anderen laufen weiter.
    func cancel(_ file: URL) {
        waiting.removeAll { $0 == file }
        guard file == current else { return }
        if waiting.isEmpty { return cancel() }
        task?.cancel()
        current = nil
        start()
    }

    /// Vergisst die Ergebnisse; die Protokolle bleiben.
    func clearOutcomes() { outcomes = [] }

    /// Hört auf und verwirft, was noch nicht fertig ist. Fertige Protokolle bleiben.
    func cancel() {
        task?.cancel()
        task = nil
        waiting = []
        current = nil
        progress = nil
        keepAwake(false)
    }

    private func keepAwake(_ on: Bool) {
        guard on != (activity != nil) else { return }
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = on ? ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Steno wandelt eine Aufnahme um") : nil
    }

    @MainActor private func work() async {
        while !Task.isCancelled, !waiting.isEmpty {
            let file = waiting.removeFirst()
            let name = file.deletingPathExtension().lastPathComponent
            current = file
            progress = Progress(name: name, remaining: waiting.count)
            keepAwake(true)
            let result: Result<MeetingLibrary.Item, Error>
            var incomplete = false
            do {
                let (item, whole) = try await convert(file, name: name)
                result = .success(item)
                incomplete = !whole
            } catch {
                result = .failure(error)
            }
            // Abgebrochen: Womöglich läuft schon die nächste Umwandlung, ihr Stand gehört nicht mehr hierher.
            guard !Task.isCancelled else {
                // In den letzten Millisekunden doch noch abgelegt: wieder weg damit, sonst käme es beim nächsten Mal doppelt.
                if case .success(let item) = result { try? FileManager.default.removeItem(at: item.folder) }
                return
            }
            let outcome = Outcome(name: name, result: result, incomplete: incomplete)
            outcomes.append(outcome)
            onOutcome?(outcome)
        }
        guard !Task.isCancelled else { return }
        current = nil
        progress = nil
        task = nil
        keepAwake(false)
    }

    /// Läuft neben dem Hauptthread. Es liegt immer nur ein Abschnitt bei Whisper: So kommen ein Diktat und ein laufendes
    /// Meeting jederzeit dazwischen, und gelesen wird nur so schnell, wie umgewandelt wird.
    /// `whole` ist falsch, wenn die Datei mittendrin nicht weiterging.
    private func convert(_ file: URL, name: String) async throws -> (item: MeetingLibrary.Item, whole: Bool) {
        try filing.checkFolder()  // nicht erst nach einer halben Stunde merken, dass sich nichts ablegen lässt
        let reader = try await RecordingReader(file)
        var chunker = Chunker(offset: 0)
        var entries: [MeetingEntry] = []
        let tracker = makeTracker()
        var roster = VoiceRoster()
        var info = MeetingInfo(title: name, startedAt: reader.recordedAt, sources: [], people: tracker == nil ? nil : [])

        func add(_ chunk: Chunker.Chunk) async throws {
            let start = Int((chunk.offset * Chunker.sampleRate).rounded())
            for piece in tracker?.split(chunk, from: start) ?? [(chunk, nil)] {
                let text = try await transcribe(piece.chunk.samples)
                guard !text.isEmpty else { continue }
                entries.append(MeetingEntry(offset: piece.chunk.offset, kind: .speech(.others, text), person: roster.person(for: piece.voice, in: &info)))
            }
        }
        var damaged: Error?
        while true {
            try Task.checkCancellation()
            let samples: [Float]
            do {
                guard let next = try reader.next() else { break }
                samples = next
            } catch {
                damaged = error  // abgebrochener Download, voller Rekorder: Was davor kam, ist trotzdem brauchbar
                break
            }
            tracker?.append(samples)
            for chunk in chunker.append(samples) { try await add(chunk) }
            if reader.duration > 0 { await report(min(1, chunker.position / reader.duration)) }
        }
        if let rest = chunker.flush() { try await add(rest) }
        guard !entries.isEmpty else { throw damaged ?? RecordingError.noSpeech }
        if damaged != nil {
            entries.append(MeetingEntry(offset: chunker.position, kind: .note(L("Ab hier ließ sich die Datei nicht mehr lesen – der Rest fehlt."))))
        }

        info.duration = max(reader.duration, chunker.position)
        if info.people?.count ?? 0 < 2 { info.othersName = L("Aufnahme") }
        try Task.checkCancellation()
        let folder = try filing.makeFolder(info)
        try filing.write(MeetingFile(info: info, entries: entries), folder)
        return (MeetingLibrary.Item(folder: folder, info: info), damaged == nil)
    }

    /// Wartet auf ein Modell, wenn gerade keins geladen ist – etwa gleich nach dem Start der App. Auf dem Hauptthread, denn
    /// `transcription` liest dort das Wörterbuch; gerechnet wird woanders.
    @MainActor private func transcribe(_ samples: [Float]) async throws -> String {
        while true {
            try Task.checkCancellation()
            if let transcription {
                setWaiting(false)
                let text = await withCheckedContinuation { done in transcription(samples) { done.resume(returning: $0) } }
                if let text { return text }  // nil: Das Modell wurde gewechselt, bevor der Abschnitt dran war
            }
            setWaiting(true)
            try await Task.sleep(for: .seconds(modelInterval))
        }
    }

    /// Nur ganze Prozent, sonst zeichnet sich die Oberfläche bei jedem gelesenen Stück neu.
    @MainActor private func report(_ fraction: Double) {
        guard !Task.isCancelled, let shown = progress, Int(fraction * 100) != shown.percent else { return }
        progress?.fraction = fraction
    }

    @MainActor private func setWaiting(_ waits: Bool) {
        guard !Task.isCancelled, let shown = progress, shown.waitsForModel != waits else { return }
        progress?.waitsForModel = waits
        keepAwake(!waits)  // auf ein Modell, das vielleicht nie kommt, soll der Mac nicht wach warten
    }
}
