#if DEBUG
import Foundation

/// Fasst eine Mitschrift aus einer Datei zusammen, nur in Debug-Builds: `Steno --summarize <mitschrift.tsv> <ergebnis.json>`.
/// Jede Zeile: Sekunden, „you“ oder „others“, Text, getrennt durch Tabulatoren. Mit `--cache <datei>` gelten Antworten von früher
/// weiter: So ist nach einer Änderung an den Regeln in Sekunden zu sehen, was sie bewirkt, die Zeit zählt dann nicht.
enum SummaryBench {
    static func run(_ transcript: String, into output: String, cache: String?) -> Int32 {
        guard let model = TextModels.shared as? LocalTextModel, model.isReady else { print("Kein Sprachmodell bereit."); return 1 }
        guard let text = try? String(contentsOfFile: transcript, encoding: .utf8) else { print("Nicht lesbar: \(transcript)"); return 1 }
        let lines = text.split(separator: "\n").compactMap { row -> MeetingSummarizer.Line? in
            let cells = row.split(separator: "\t").map(String.init)
            guard cells.count == 3, let offset = TimeInterval(cells[0]) else { return nil }
            return .init(offset: offset, speaker: cells[1] == "you" ? .you : .others, text: cells[2])
        }
        let memory = cache.map { Memory(model, file: $0) }
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            defer { done.signal() }
            let start = Date.now
            let language = TextPolish.language(of: lines.map(\.text).joined(separator: " "), setting: "auto")
            do {
                let summary = try await MeetingSummarizer(model: memory ?? model, language: language, log: { print($0) }).summarize(lines)
                memory?.save()
                let seconds = Date.now.timeIntervalSince(start)
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
                try encoder.encode(Result(language: language, seconds: seconds, summary: summary)).write(to: URL(fileURLWithPath: output))
                print("\(language), \(Int(seconds)) s → \(output)")
            } catch {
                print("Fehler: \(error)")
            }
        }
        done.wait()
        return 0
    }

    private final class Memory: LocalTextModel, @unchecked Sendable {
        private let model: any LocalTextModel
        private let file: URL
        private var known: [String: String]

        init(_ model: any LocalTextModel, file: String) {
            self.model = model
            self.file = URL(fileURLWithPath: file)
            known = (try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: self.file))) ?? [:]
        }

        var isReady: Bool { model.isReady }
        var characterLimit: Int { model.characterLimit }
        func prepare(instruction: String) {}
        func rewrite(_ text: String, instruction: String) async throws -> String { try await rewritePatiently(text, instruction: instruction) }
        func rewritePatiently(_ text: String, instruction: String) async throws -> String {
            let key = instruction + "\n§\n" + text
            if let reply = known[key] { return reply }
            let reply = try await model.rewritePatiently(text, instruction: instruction)
            known[key] = reply
            return reply
        }
        func save() { try? JSONEncoder().encode(known).write(to: file) }
    }

    private struct Result: Codable {
        var language: String
        var seconds: Double
        var summary: MeetingSummary
    }
}
#endif
