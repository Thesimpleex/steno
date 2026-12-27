import CryptoKit
import Foundation

/// Ob Steno Personen unterscheiden soll, und das Modell dafür: laden, prüfen, löschen.
///
/// Das Modell kommt nur auf ausdrücklichen Wunsch auf den Mac. Fehlt es, heißen alle anderen wie bisher „Andere“.
final class SpeakerModelStore: ObservableObject {
    enum State: Equatable {
        case missing
        case loading(received: Int64)
        case checking
        case ready
        case failed(String)
    }

    static let shared = SpeakerModelStore()

    @Published private(set) var state: State
    /// Der Wunsch bleibt gespeichert, auch solange das Modell noch lädt.
    @Published private(set) var isOn: Bool

    private let folder: URL
    private let files: [SpeakerModelFiles.File]
    private let defaults: UserDefaults
    /// Holt eine Datei und meldet unterwegs, wie viel da ist. Die Tests setzen eine Attrappe ein.
    private let fetch: (URL, @escaping (Int64) -> Void) async throws -> URL
    /// Öffnet das Modell in diesem Ordner.
    private let open: (URL) throws -> VoiceTracking
    private var task: Task<Void, Never>?
    /// Ein abgebrochener Download, der noch aufräumt.
    private var ending: Task<Void, Never>?

    private static let key = "personenUnterscheiden"
    private static let uselessKey = "personenModellFehler"

    init(folder: URL = Paths.models.appendingPathComponent("nemotron-3-diarization", isDirectory: true),
         files: [SpeakerModelFiles.File] = SpeakerModelFiles.all, defaults: UserDefaults = .standard,
         fetch: @escaping (URL, @escaping (Int64) -> Void) async throws -> URL = Download.file,
         open: @escaping (URL) throws -> VoiceTracking = { VoiceStream(try SpeakerModel(folder: $0).listen) }) {
        self.folder = folder
        self.files = files
        self.defaults = defaults
        self.fetch = fetch
        self.open = open
        isOn = defaults.bool(forKey: Self.key)
        state = Self.isComplete(folder, files) ? .ready : .missing
        if state == .missing, isOn, let useless { state = .failed(useless.message) }
    }

    /// Woran diese Fassung des Modells auf diesem Mac scheiterte, auch über einen Neustart hinweg.
    private var useless: Failure? {
        get {
            let noted = defaults.stringArray(forKey: Self.uselessKey) ?? []
            return noted.first == SpeakerModelFiles.revision ? noted.last.flatMap(Failure.init) : nil
        }
        set { defaults.set(newValue.map { [SpeakerModelFiles.revision, $0.rawValue] }, forKey: Self.uselessKey) }
    }

    /// Eine neue Spur für ein Meeting oder eine Aufnahme; nil, wenn niemand unterschieden werden soll oder kann.
    /// Dauert beim ersten Mal ein paar Sekunden – nicht auf dem Hauptthread aufrufen.
    func makeTracker() -> VoiceTracking? {
        guard defaults.bool(forKey: Self.key), Self.isComplete(folder, files) else { return nil }
        return try? open(folder)
    }

    /// Einschalten lädt das Modell, falls es fehlt. Ausschalten hält einen laufenden Download an, behält aber, was fertig ist.
    func turn(on: Bool) {
        isOn = on
        defaults.set(on, forKey: Self.key)
        if on { load() } else { cancel() }
    }

    /// Nimmt das Modell vom Mac. Personen in fertigen Protokollen bleiben.
    func delete() {
        turn(on: false)
        try? FileManager.default.removeItem(at: folder)
        state = .missing
    }

    /// Von selbst weiterladen, was noch fehlt – etwa nach einem Neustart. Nicht aber, wenn das Geladene nichts taugte: Dieselben
    /// 200 MB noch einmal zu holen, hilft höchstens, wenn es jemand ausdrücklich will.
    func resume() {
        if useless == nil { load() }
    }

    func load() {
        guard isOn, task == nil, state != .ready else { return }
        // Räumt noch ein abgebrochener Versuch auf, sagt der Ordner nichts: Womöglich verschwindet das Modell gleich wieder.
        guard ending != nil || !Self.isComplete(folder, files) else { return state = .ready }
        let free = (try? folder.deletingLastPathComponent().resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage ?? .max
        let needed = files.reduce(0) { $0 + $1.bytes } + 500_000_000
        guard free > needed else {
            state = .failed(L("Nicht genug Speicherplatz frei (%@ nötig).", ByteCountFormatter.string(fromByteCount: needed, countStyle: .file)))
            return
        }
        state = .loading(received: 0)
        task = Task { @MainActor [weak self, ending] in
            await ending?.value
            do {
                try Task.checkCancellation()
                if let self, !Self.isComplete(self.folder, self.files) { try await self.download() }
                guard !Task.isCancelled else { return }
                self?.useless = nil
                self?.state = .ready
            } catch {
                guard !Task.isCancelled else { return }
                if let failure = error as? Failure, failure != .refused { self?.useless = failure }
                self?.state = .failed((error as? Failure)?.message ?? error.localizedDescription)
            }
            self?.task = nil
        }
    }

    private func cancel() {
        task?.cancel()
        if let task { ending = task }
        task = nil
        guard state != .ready else { return }
        state = .missing
        // Wurde das Modell gerade noch fertig, soll es sich auch löschen lassen.
        Task { @MainActor [ending] in
            await ending?.value
            if self.ending == ending { self.ending = nil }
            if self.state == .missing, Self.isComplete(self.folder, self.files) { self.state = .ready }
        }
    }

    // MARK: Laden

    private enum Failure: String, Error {
        case refused, damaged, unusable

        var message: String {
            switch self {
            case .refused: return L("Der Server hat die Datei nicht geliefert.")
            case .damaged: return L("Die Prüfsumme stimmt nicht – bitte Steno aktualisieren.")
            case .unusable: return L("Das Modell lässt sich auf diesem Mac nicht öffnen.")
            }
        }
    }

    /// Erst wenn jede Datei da ist und stimmt, bekommt der Ordner seinen Namen – ein halbes Modell gibt es nicht.
    @MainActor private func download() async throws {
        let staging = folder.appendingPathExtension("teil")
        try? FileManager.default.removeItem(at: staging)
        defer { try? FileManager.default.removeItem(at: staging) }
        var done: Int64 = 0
        for file in files {
            let before = done
            let received = try await fetch(SpeakerModelFiles.base.appendingPathComponent(file.source)) { [weak self] bytes in
                DispatchQueue.main.async { self?.report(before + bytes) }
            }
            try Task.checkCancellation()
            if file.bytes > 10_000_000 { state = .checking }
            let target = staging.appendingPathComponent(file.path)
            try await Task.detached(priority: .utility) {
                defer { try? FileManager.default.removeItem(at: received) }
                guard Self.matches(received, file) else { throw Failure.damaged }
                try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try FileManager.default.moveItem(at: received, to: target)
            }.value
            try Task.checkCancellation()
            done += file.bytes
        }
        // Einmal öffnen: Core ML richtet das Modell für diesen Mac ein, das dauert beim ersten Mal einige Sekunden. Und was sich
        // hier nicht öffnen lässt, soll gar nicht erst als fertig gelten.
        let (folder, open) = (folder, open)
        try await Task.detached(priority: .utility) {
            try? FileManager.default.removeItem(at: folder)
            try FileManager.default.moveItem(at: staging, to: folder)
            do { _ = try open(folder) } catch {
                try? FileManager.default.removeItem(at: folder)
                throw Failure.unusable
            }
        }.value
    }

    /// Höchstens ein Schritt je Prozent, sonst zeichnet sich die Seite ständig neu.
    private func report(_ received: Int64) {
        guard case .loading(let shown) = state, task != nil, received - shown > SpeakerModelFiles.bytes / 100 else { return }
        state = .loading(received: received)
    }

    /// Die Größen genügen: Geprüft wurde beim Laden, und 200 MB bei jedem Start neu zu lesen, wäre Verschwendung.
    private static func isComplete(_ folder: URL, _ files: [SpeakerModelFiles.File]) -> Bool {
        files.allSatisfy { size(of: folder.appendingPathComponent($0.path)) == $0.bytes }
    }

    private static func size(of file: URL) -> Int64? {
        (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int64
    }

    private static func matches(_ url: URL, _ file: SpeakerModelFiles.File) -> Bool {
        guard size(of: url) == file.bytes, let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        var hash = SHA256()
        while let part = try? handle.read(upToCount: 8 << 20), !part.isEmpty { hash.update(data: part) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined() == file.sha256
    }

    // MARK: Netz

    /// Eine Datei holen, mit Fortschritt. Bricht die Aufgabe ab, bricht auch der Download ab.
    enum Download {
        static func file(_ url: URL, progress: @escaping (Int64) -> Void) async throws -> URL {
            let watcher = Watcher(progress)
            let (location, response) = try await URLSession.shared.download(from: url, delegate: watcher)
            guard let status = (response as? HTTPURLResponse)?.statusCode, 200..<300 ~= status else {
                try? FileManager.default.removeItem(at: location)
                throw Failure.refused
            }
            return location
        }

        private final class Watcher: NSObject, URLSessionTaskDelegate {
            private let progress: (Int64) -> Void
            private var observation: NSKeyValueObservation?

            init(_ progress: @escaping (Int64) -> Void) { self.progress = progress }

            func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
                observation = task.observe(\.countOfBytesReceived) { [progress] task, _ in progress(task.countOfBytesReceived) }
            }
        }
    }
}
