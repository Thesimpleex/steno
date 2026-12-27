#if DEBUG
import Foundation

/// Misst das Glätten an einem Testsatz, nur in Debug-Builds:
///
///     Steno --polish <fälle.jsonl> <ergebnis.jsonl> [--replay <früheres ergebnis.jsonl>]
///
/// Jede Zeile braucht „id“, „app“ (mail, chat, other), „lang“ und „raw“; dazu kommen „out“, „proposal“, „ms“ und „skipped“.
/// Mit `--replay` gelten die Vorschläge von damals: So lassen sich die Regeln in Sekunden nachmessen, die Zeiten zählen dann nicht.
enum PolishBench {
    static func run(_ cases: String, into output: String, replay: String?) -> Int32 {
        guard let model = TextModels.shared, model.isReady else { print("Kein Sprachmodell bereit."); return 1 }
        guard let lines = try? String(contentsOfFile: cases, encoding: .utf8).split(separator: "\n") else { print("Nicht lesbar: \(cases)"); return 1 }
        func parse(_ line: Substring) -> [String: Any]? { (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] }
        var known: [String: String] = [:]
        for line in (replay.flatMap { try? String(contentsOfFile: $0, encoding: .utf8) } ?? "").split(separator: "\n") {
            if let item = parse(line), let id = item["id"] as? String, let proposal = item["proposal"] as? String { known[id] = proposal }
        }
        let proposals = known
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            var results: [String] = []
            for line in lines {
                guard var item = parse(line), let raw = item["raw"] as? String else { continue }
                let style: PolishStyle = ["mail": .mail, "chat": .chat][item["app"] as? String ?? ""] ?? .plain
                let recorder = Recorder(model: model)
                recorder.known = proposals[item["id"] as? String ?? ""]
                if replay == nil { (model as? LocalTextModel)?.prepare(instruction: PolishPrompt.instruction(style, language: item["lang"] as? String ?? "auto")) }
                if replay == nil { try? await Task.sleep(for: .milliseconds(150)) }
                let start = Date.now
                let result = await TextPolish.polish(raw, style: style, language: item["lang"] as? String ?? "auto", model: recorder)
                item["ms"] = Int(Date.now.timeIntervalSince(start) * 1000)
                item["out"] = result.text
                item["skipped"] = result.skipped?.rawValue
                item["proposal"] = recorder.proposal
                if let data = try? JSONSerialization.data(withJSONObject: item, options: [.sortedKeys, .withoutEscapingSlashes]) {
                    results.append(String(decoding: data, as: UTF8.self))
                }
            }
            try? (results.joined(separator: "\n") + "\n").write(toFile: output, atomically: true, encoding: .utf8)
            print("\(results.count) Fälle → \(output)")
            done.signal()
        }
        done.wait()
        return 0
    }

    private final class Recorder: TextModel, @unchecked Sendable {
        let model: any TextModel
        var proposal: String?
        var known: String?
        init(model: any TextModel) { self.model = model }
        var isReady: Bool { model.isReady }

        func rewrite(_ text: String, instruction: String) async throws -> String {
            if let known, !known.hasPrefix("Fehler") {
                proposal = known
                return known
            }
            do {
                let answer = try await model.rewrite(text, instruction: instruction)
                proposal = answer
                return answer
            } catch {
                proposal = "Fehler: \(error)"
                throw error
            }
        }
    }
}
#endif
