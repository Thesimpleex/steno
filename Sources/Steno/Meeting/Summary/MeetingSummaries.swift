import Foundation

/// Fasst beendete Meetings und umgewandelte Aufnahmen im Hintergrund zusammen, eins nach dem anderen. Diktate haben Vorrang.
/// Nur auf dem Hauptthread benutzen.
final class MeetingSummaries: ObservableObject {
    enum Status: Equatable {
        case waiting
        /// 0…1
        case running(Double)
        case failed
    }

    static let shared = MeetingSummaries(model: TextModels.shared as? LocalTextModel, open: .standard, isOn: { Settings.summaries })

    /// Nach dem Namen des Ordners; fertige stehen nicht mehr darin.
    @Published private(set) var status: [String: Status] = [:]
    /// Eine Zusammenfassung steht in der Ablage.
    var onDone: () -> Void = {}

    private let model: (any LocalTextModel)?
    /// Merkt sich, was noch aussteht: Wird Steno mittendrin beendet, geht es beim nächsten Start weiter.
    private let open: UserDefaults?
    private static let openKey = "openSummaries"
    private var waiting: [URL] = []
    private var task: Task<Void, Never>?

    private let isOn: () -> Bool

    init(model: (any LocalTextModel)?, open: UserDefaults? = nil, isOn: @escaping () -> Bool = { true }) {
        self.isOn = isOn
        self.model = model
        self.open = open
    }

    /// Beim Start: Was letztes Mal nicht fertig wurde.
    func resume() {
        for path in open?.stringArray(forKey: Self.openKey) ?? [] {
            let folder = URL(fileURLWithPath: path, isDirectory: true)
            if let file = MeetingStore.read(folder), file.summary == nil { add(folder) } else { setOpen(folder, false) }
        }
    }

    /// Steno wird mitten im Meeting beendet: Zusammengefasst wird beim nächsten Start.
    func postpone(_ folder: URL) { if isAvailable { setOpen(folder, true) } }

    private func setOpen(_ folder: URL, _ isOpen: Bool) {
        guard let open else { return }
        let others = (open.stringArray(forKey: Self.openKey) ?? []).filter { $0 != folder.path }
        open.set(isOpen ? others + [folder.path] : others, forKey: Self.openKey)
    }

    var isAvailable: Bool { isOn() && model?.isReady == true }

    func status(of folder: URL) -> Status? { status[folder.lastPathComponent] }

    /// Stellt das Meeting hinten an. Ohne Sprachmodell geschieht nichts, dann bleibt es bei der Mitschrift.
    func add(_ folder: URL) {
        guard isAvailable, [nil, .failed].contains(status(of: folder)) else { return }
        status[folder.lastPathComponent] = .waiting
        setOpen(folder, true)
        waiting.append(folder)
        guard task == nil else { return }
        task = Task { @MainActor [weak self] in await self?.work() }
    }

    @MainActor private func work() async {
        // Wie bei der Umwandlung: Es soll auch fertig werden, wenn niemand den Mac anfasst.
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Steno fasst ein Meeting zusammen")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        while !waiting.isEmpty {
            let folder = waiting.removeFirst(), name = folder.lastPathComponent
            status[name] = .running(0)
            do {
                try await summarize(folder) { [weak self] fraction in
                    DispatchQueue.main.async { if case .running = self?.status[name] { self?.status[name] = .running(fraction) } }
                }
                status[name] = nil
                onDone()
            } catch {
                status[name] = .failed
            }
            setOpen(folder, false)
        }
        task = nil
    }

    /// Läuft neben dem Hauptthread.
    private func summarize(_ folder: URL, progress: @escaping (Double) -> Void) async throws {
        guard let model, let file = MeetingStore.read(folder) else { throw CocoaError(.fileReadCorruptFile) }
        let lines = file.entries.sorted { $0.offset < $1.offset }.compactMap { entry -> MeetingSummarizer.Line? in
            guard case .speech(let speaker, let text) = entry.kind else { return nil }
            return .init(offset: entry.offset, speaker: speaker, text: text)
        }
        let language = TextPolish.language(of: lines.map(\.text).joined(separator: " "), setting: "auto")
        var summary = try await MeetingSummarizer(model: model, language: language).summarize(lines, progress: progress)
        // Inzwischen kann jemand das Meeting in den Papierkorb gelegt haben: Dann soll sein Ordner nicht wieder auftauchen.
        guard var current = MeetingStore.read(folder) else { return }
        let noted = current.entries.compactMap { entry -> String? in
            if case .task(let text) = entry.kind { return text } else { return nil }
        }
        // Steht schon unter „Aufgaben“.
        summary.tasks.removeAll { task in noted.contains { SummaryEvidence.isSame($0, task.text) && !SummaryEvidence.differ($0, task.text) } }
        // Das Protokoll ist eine Textdatei, in der jemand weitergeschrieben haben kann. Das darf nicht verloren gehen.
        let path = folder.appendingPathComponent(MeetingFile.markdownName)
        let written = try? String(contentsOf: path, encoding: .utf8)
        let isEdited = written != nil && written != MeetingMarkdown.render(current)
        current.summary = summary
        if isEdited, let written {
            try MeetingStore.write(current, to: folder, markdown: MeetingMarkdown.insert(summary, into: written))
        } else if written == nil, FileManager.default.fileExists(atPath: path.path) {
            // Ein anderes Programm hat es nicht als UTF-8 gespeichert. Raten könnte Umlaute zerstören: Die Zusammenfassung steht dann nur in der App.
            try MeetingStore.write(current, to: folder, markdown: nil)
        } else {
            try MeetingStore.write(current, to: folder)
        }
    }
}
