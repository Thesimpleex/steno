import Foundation

/// Fasst eine Mitschrift zusammen: Abschnitt für Abschnitt, damit auch lange Meetings in das kleine Modell passen.
///
/// Jeder Punkt muss sich an der Stelle belegen lassen, die das Modell nennt: Zahlen, Namen und die meisten Wörter stehen dort,
/// und zu Entscheidungen und Aufgaben wird das Modell noch einmal einzeln gefragt. Was durchfällt, fehlt in der Zusammenfassung.
struct MeetingSummarizer {
    struct Line: Equatable {
        var offset: TimeInterval
        var speaker: Speaker
        var text: String
    }

    struct Candidate: Equatable {
        enum Kind { case decision, task, keyPoint }
        var kind: Kind
        var line: Int
        var text: String
        var owner: String?
        var due: String?
        /// Zuerst als Entscheidung gemeldet: Dann ist es wichtig, auch wenn es am Ende nur eine Aussage ist.
        var isWeighty = false
        /// Jemand hat es in genau diesem Beitrag selbst zugesagt.
        var isPromise = false
    }

    /// „Umzug am 4. Juli“ gilt nicht mehr, stattdessen „Umzug am 18. Juli“.
    struct Correction: Equatable {
        var line: Int
        var old: String
        var new: String
    }

    let model: any LocalTextModel
    let language: String
    var log: (String) -> Void = { _ in }
    /// So lange wartet eine gescheiterte Frage bis zum nächsten Versuch, in Sekunden.
    var pause: Double = 3

    /// So viele Zeichen gehen auf einmal an das Modell: zwei bis drei Minuten Gespräch. Bei mehr übersieht es zu viel.
    static let windowLength = 2_000
    /// So viele Beiträge vor und nach der genannten Stelle gehören noch zum Beleg.
    static let before = 7, after = 3

    func summarize(_ lines: [Line], progress: @escaping (Double) -> Void = { _ in }) async throws -> MeetingSummary {
        let prompt = SummaryPrompt.language(language), followUp = SummaryFollowUp.language(language)
        var evidence = SummaryEvidence(lines, language: language, prompt: prompt)
        evidence.log = log
        let windows = Self.windows(lines)
        var found: [Candidate] = []
        var corrections: [Correction] = []
        var gaps: [TimeInterval] = []
        var asked: Set<Int> = []
        for (index, window) in windows.enumerated() {
            do {
                try await read(window, index)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // Ein Abschnitt, den das Modell nicht verarbeitet, soll nicht den ganzen Rest kosten. Fehlt viel, ist es keine Zusammenfassung.
                gaps.append(lines[window.lowerBound].offset)
                log("  übersprungen: \(error)")
                guard gaps.count * 3 <= windows.count else { throw error }
            }
            progress(Double(index + 1) / Double(windows.count + 1))
        }

        func read(_ window: Range<Int>, _ index: Int) async throws {
            let text = excerpt(window, of: lines, prompt)
            log("— Abschnitt \(index + 1), \(MeetingMarkdown.timestamp(lines[window.lowerBound].offset))")
            var candidates: [Candidate] = []
            // Zuerst die Zusagen im Vorbeigehen: Die Antworten sind genauer als die Liste aus dem ganzen Abschnitt.
            for line in window where !asked.contains(line) && followUp.soundsLikePromise(lines[line].text) {
                asked.insert(line)
                let around = max(0, line - 4)..<min(lines.count, line + 3)
                let said = around.map { speech($0, lines, prompt) }.joined(separator: "\n") + "\n\n" + followUp.remark + " " + speech(line, lines, prompt)
                guard var promise = Self.parsePromise(try await ask(said, followUp.promise), line: line) else { continue }
                promise.isPromise = true
                if lines[line].speaker == .you { promise.owner = prompt.you }
                candidates.append(promise)
            }
            for (kind, question) in [(Candidate.Kind.decision, prompt.decisions), (.task, prompt.tasks), (.keyPoint, prompt.keyPoints)] {
                candidates += Self.parse(try await ask(text, question), kind: kind, window: window)
            }
            if window.contains(where: { evidence.mayCorrect($0) }) {
                corrections += Self.parseCorrections(try await ask(text, prompt.corrections), window: window)
            }
            for candidate in candidates {
                guard let item = evidence.prove(candidate) else { log("  unbelegt: \(candidate.text)"); continue }
                if let known = found.firstIndex(where: { $0.kind == item.kind && evidence.isDuplicate($0, item) }) {
                    if evidence.isFuller(item, than: found[known]) { found[known].text = item.text }
                    continue
                }
                // „Ich schick das bis Freitag raus“ ist eindeutig. Die Rückfrage verwirft davon mehr Richtiges als Falsches.
                if !(item.isPromise && item.due != nil) {
                    guard try await holds(item, lines, prompt) else { log("  verworfen: \(item.text)"); continue }
                }
                found.append(item)
            }
        }
        found.removeAll { item in
            guard item.kind == .keyPoint, evidence.isCorrectedLater(item) else { return false }
            log("  berichtigt: \(item.text)")
            return true
        }
        for correction in corrections {
            let named = found.filter { evidence.isWithdrawn($0, by: correction) }
            guard !named.isEmpty else { continue }
            // Was damals mit anderen Worten dasselbe sagte, gilt auch nicht mehr.
            let gone = found.filter { item in item.line < correction.line && named.contains { $0 == item || evidence.covers(item, $0) } }
            gone.forEach { log("  überholt: \($0.text)") }
            found.removeAll { gone.contains($0) }
            // Was stattdessen gilt, soll nicht fehlen – und wie das Alte unter den Entscheidungen stehen.
            guard gone.contains(where: { $0.kind == .decision }), let item = evidence.prove(Candidate(kind: .decision, line: correction.line, text: correction.new)),
                  !found.contains(where: { $0.kind == .decision && SummaryEvidence.isSame($0.text, item.text) }), try await holds(item, lines, prompt) else { continue }
            found.removeAll { SummaryEvidence.isSame($0.text, item.text) }
            found.append(item)
        }
        let promises = found.filter(\.isPromise)
        found.removeAll { item in item.kind == .decision && promises.contains { evidence.isPromised(item, by: $0) } }
        // Beschlossen und eine halbe Stunde später mit anderen Worten umgeworfen: Das sieht nur, wer beide Stellen nebeneinander legt.
        for item in found where item.kind != .keyPoint && found.contains(item) {
            guard let (line, new) = try await change(of: item) else { continue }
            let gone = found.filter { $0.line < line && ($0 == item || evidence.covers($0, item)) }
            found.removeAll { gone.contains($0) }
            // Auch eine verschobene Aufgabe steht dann mit dem neuen Termin da; ob das eine Entscheidung ist, klärt sich gleich.
            guard let new, !found.contains(where: { $0.kind == .decision && SummaryEvidence.isSame($0.text, new.text) }), try await holds(new, lines, prompt) else { continue }
            found.append(new)
        }
        // Nicht alles, was als Entscheidung gemeldet wird, ist eine.
        for i in found.indices where found[i].kind == .decision {
            let sort = try await choice(found[i], lines, prompt, prompt.sort, mayFail: true)
            if sort == "A", evidence.hasDeadline(found[i].text) {
                found[i].kind = .task
            } else if sort == "C" {
                found[i].kind = .keyPoint
                found[i].isWeighty = true
            }
        }
        // Wer: „Ich“ nur nach Rückfrage, ein Name nur, wenn er an der Stelle eindeutig ist.
        let people = Set(found.compactMap(\.owner)).subtracting([prompt.you, prompt.others])
        for i in found.indices where found[i].kind == .task {
            var item = found[i]
            let owner = item.owner
            item.owner = nil
            if owner == prompt.you || lines[item.line].speaker == .you && owner == nil {
                if lines[item.line].speaker == .you {
                    if try await choice(item, lines, prompt, prompt.isMine, mayFail: true) == "A" { item.owner = prompt.you }
                }
            } else if let owner, owner != prompt.others, evidence.isOwner(owner, of: item, among: people) {
                item.owner = owner
            }
            found[i] = item
        }
        // „Gabi: Bettlaken falten“ ohne Termin ist oft nur Gerede. Das bleibt nur, wenn es auch für sich allein nach einer Aufgabe klingt.
        var idle: [Candidate] = []
        for item in found where item.kind == .task && item.owner != nil && item.due == nil && !evidence.hasDeadline(item.text) {
            let sort = try await choice(item, lines, prompt, prompt.sort, mayFail: true)
            let isTask = sort == "A" || item.isPromise && item.owner == prompt.you && sort == "D"
            if !isTask { log("  keine Aufgabe: \(item.text)"); idle.append(item) }
        }
        found.removeAll { idle.contains($0) }
        // Auch eine Zahl wird manchmal erst viel später richtiggestellt. Gefragt wird nur zu dem, was in die Zusammenfassung käme.
        var valid = distinct(found, evidence), checked: [Candidate] = []
        while let item = Self.mostTelling(valid, lines, evidence).first(where: { !checked.contains($0) }) {
            checked.append(item)
            if evidence.figures(in: item.text) > 0, try await change(of: item) != nil { valid.removeAll { $0 == item } }
        }
        var result = summary(of: valid, lines, evidence, you: prompt.you)
        if !gaps.isEmpty { result.gaps = gaps }
        return result

        /// Wo es später anders kommt und was dann gilt. nil: Es bleibt dabei.
        func change(of item: Candidate) async throws -> (line: Int, new: Candidate?)? {
            guard let line = evidence.laterMention(of: item) else { return nil }
            let around = Self.excerptRange(from: max(item.line + 1, line - 2), lines)
            let text = [item.text, item.due].compactMap { $0 }.joined(separator: " ")
            guard let reply = try await answer(excerpt(around, of: lines, prompt) + "\n\n" + followUp.agreed + " " + text, followUp.later) else { return nil }
            // „Die Änderung steht in der vierten Zeile: …“ sagt das Modell gern vorweg.
            let row = String(reply.split(whereSeparator: \.isNewline).first ?? "").replacing(#/(?:Die Änderung|The change|Le changement|Il cambiamento|El cambio)[^:]*:\s*/#, with: "")
            guard let change = Self.parse(row, kind: .decision, window: around).first else { return nil }
            if let new = evidence.prove(change), evidence.replaces(new, item) {
                log("  später geändert: \(item.text) → \(new.text)")
                return (new.line, new)
            }
            guard evidence.cancels(change, item, followUp.cancelled) else { return nil }
            log("  später abgesagt: \(item.text) → \(change.text)")
            return (change.line, nil)
        }
    }

    /// Einzeln noch einmal gefragt, mit dem, was um die Stelle herum gesagt wurde.
    private func holds(_ item: Candidate, _ lines: [Line], _ prompt: SummaryPrompt) async throws -> Bool {
        guard try await choice(item, lines, prompt, prompt.check(item.kind)) == "A" else { return false }
        // Verabredungen aus der Plauderei gehören nicht ins Protokoll. Bei Aufgaben und Kernaussagen kostet die Frage mehr, als sie bringt.
        if item.kind != .decision { return true }
        return try await choice(item, lines, prompt, prompt.isWork, label: prompt.point) == "A"
    }

    private func choice(_ item: Candidate, _ lines: [Line], _ prompt: SummaryPrompt, _ question: String, label: String? = nil, mayFail: Bool = false) async throws -> Character? {
        let around = max(0, item.line - Self.before)..<min(lines.count, item.line + Self.after + 1)
        let owner = item.owner == prompt.others ? nil : item.owner  // „Andere: …“ sagt nichts und verwirrt nur
        let text = [owner.map { $0 + ": " + item.text } ?? item.text, item.due].compactMap { $0 }.joined(separator: ", ")
        let input = excerpt(around, of: lines, prompt) + "\n\n" + (label ?? prompt.statement) + " " + text
        guard let reply = mayFail ? try await answer(input, question) : try await ask(input, question) else { return nil }
        // Nur ein einzelner Buchstabe ist eine Antwort: „Als Sprachmodell kann ich …“ beginnt auch mit A.
        let letters = reply.filter(\.isLetter)
        return letters.count == 1 ? letters.first : nil
    }

    /// Für Nachfragen, wenn alles gelesen ist: Scheitert eine einzelne, bleibt der Punkt, wie er ist, statt dass alles verloren geht.
    private func answer(_ text: String, _ question: String) async throws -> String? {
        do { return try await ask(text, question) } catch let error where !(error is CancellationError) {
            log("  unbeantwortet: \(error)")
            return nil
        }
    }

    private func ask(_ text: String, _ question: String) async throws -> String {
        let start = Date.now
        let reply = try await patiently(text, question).trimmingCharacters(in: .whitespacesAndNewlines)
        log("[\(question.prefix(24))… \(Int(Date.now.timeIntervalSince(start) * 1000)) ms]\n\(reply)")
        return reply
    }

    /// Ein Fehler ist oft vorübergehend, etwa wenn der Mac gerade sehr beschäftigt ist.
    private func patiently(_ text: String, _ question: String) async throws -> String {
        for attempt in 1...2 {
            do { return try await model.rewritePatiently(text, instruction: question) } catch let error where !(error is CancellationError) {
                log("  Versuch \(attempt) gescheitert: \(error)")
                try await Task.sleep(for: .seconds(pause * Double(attempt)))
            }
        }
        return try await model.rewritePatiently(text, instruction: question)
    }

    private func excerpt(_ range: Range<Int>, of lines: [Line], _ prompt: SummaryPrompt) -> String {
        range.map { "[\($0 - range.lowerBound + 1)] " + speech($0, lines, prompt) }.joined(separator: "\n")
    }

    private func speech(_ line: Int, _ lines: [Line], _ prompt: SummaryPrompt) -> String {
        (lines[line].speaker == .you ? prompt.you : prompt.others) + ": " + lines[line].text
    }

    /// Von hier an so viel, wie das Modell für eine einzelne Frage gut überblickt.
    private static func excerptRange(from start: Int, _ lines: [Line]) -> Range<Int> {
        var end = start, length = 0
        while end < lines.count, end < start + 16, length < 2_200 {
            length += lines[end].text.count
            end += 1
        }
        return start..<end
    }

    /// Ohne Doppeltes. Bei Aufgaben gewinnt die selbst zugesagte, dann die Fassung mit Namen oder Termin, sonst die erste.
    private func distinct(_ found: [Candidate], _ evidence: SummaryEvidence) -> [Candidate] {
        func rank(_ item: Candidate) -> Int { (item.isPromise ? 0 : 4) + (item.owner == nil ? 2 : 0) + (item.due == nil ? 1 : 0) }
        var valid: [Candidate] = []
        for kind in [Candidate.Kind.decision, .task, .keyPoint] {
            let items = found.filter { $0.kind == kind }.sorted { (rank($0), $0.line) < (rank($1), $1.line) }
            for item in items where !valid.contains(where: { evidence.isDuplicate(item, $0) }) { valid.append(item) }
        }
        return valid.sorted { $0.line < $1.line }
    }

    private func summary(of valid: [Candidate], _ lines: [Line], _ evidence: SummaryEvidence, you: String) -> MeetingSummary {
        let decisions = valid.filter { $0.kind == .decision }
        // Ohne Namen und ohne Termin war es meist nur so dahingesagt.
        let tasks = valid.filter { $0.kind == .task && ($0.owner != nil || $0.due != nil || evidence.hasDeadline($0.text)) }
        let points = Self.mostTelling(valid, lines, evidence)
        return MeetingSummary(keyPoints: points.map { .init(text: $0.text, offset: lines[$0.line].offset) },
                              decisions: decisions.map { .init(text: $0.text, offset: lines[$0.line].offset) },
                              tasks: tasks.map { task in
                                  let yours = task.owner == you
                                  return .init(text: task.text, offset: lines[task.line].offset, owner: yours ? nil : task.owner, isYours: yours, due: task.due)
                              })
    }

    /// Je länger das Meeting, desto mehr Kernaussagen, über die ganze Zeit verteilt. Zuerst die mit Zahlen: Das Modell selbst nimmt fast nur
    /// die ersten, und was ohne Zahl auskommt, ist oft Geplauder.
    private static func mostTelling(_ valid: [Candidate], _ lines: [Line], _ evidence: SummaryEvidence) -> [Candidate] {
        let most = min(15, max(4, Int((lines.last?.offset ?? 0) / 240)))
        var chosen: [Candidate] = [], left = valid.filter { $0.kind == .keyPoint }.map { (item: $0, figures: evidence.figures(in: $0.text)) }
        func weight(_ point: (item: Candidate, figures: Double)) -> Double {
            let isClose = chosen.contains { abs(lines[$0.line].offset - lines[point.item.line].offset) < 120 }
            return min(2, point.figures + (point.item.isWeighty ? 1.5 : 0)) - (isClose ? 1 : 0)
        }
        while chosen.count < most, let best = left.max(by: { (weight($0), -$0.item.line) < (weight($1), -$1.item.line) }) {
            guard best.item.isWeighty || best.figures > 0 || chosen.count < 3 else { break }
            chosen.append(best.item)
            left.removeAll { $0.item == best.item }
        }
        return chosen.sorted { $0.line < $1.line }
    }

    static func windows(_ lines: [Line]) -> [Range<Int>] {
        var result: [Range<Int>] = []
        var start = 0, length = 0
        for i in lines.indices {
            if length + lines[i].text.count > windowLength, i > start {
                result.append(start..<i)
                // Zwei Beiträge doppelt: Was genau an der Grenze gesagt wird, soll nicht aus dem Zusammenhang gerissen sein.
                start = max(start + 1, i - 2)
                length = lines[start..<i].reduce(0) { $0 + $1.text.count + 12 }
            }
            length += lines[i].text.count + 12
        }
        if start < lines.count { result.append(start..<lines.count) }
        return result
    }

    static func parseCorrections(_ reply: String, window: Range<Int>) -> [Correction] {
        reply.split(whereSeparator: \.isNewline).compactMap { row in
            guard let match = row.firstMatch(of: #/\[(\d+)\]\s*([^|]+)(?:\|(.*))?/#), let number = Int(match.1), 1...window.count ~= number else { return nil }
            return Correction(line: window.lowerBound + number - 1, old: match.2.trimmingCharacters(in: .whitespaces),
                              new: (match.3 ?? "").trimmingCharacters(in: .whitespaces))
        }
    }

    /// „beim Caterer anrufen | bis Freitag“. Nur die erste Zeile zählt, und nichts, was bloß den Beitrag wiederholt.
    static func parsePromise(_ reply: String, line: Int) -> Candidate? {
        guard let row = reply.split(whereSeparator: \.isNewline).first?.replacing(#/^\s*\[\d+\]\s*/#, with: ""), row.contains("|"),
              let task = parse("[1] – | " + row, kind: .task, window: line..<line + 1).first, 4...110 ~= task.text.count, !task.text.contains(": ") else { return nil }
        return task
    }

    static func parse(_ reply: String, kind: Candidate.Kind, window: Range<Int>) -> [Candidate] {
        reply.split(whereSeparator: \.isNewline).compactMap { row in
            guard let match = row.firstMatch(of: #/(?:\[|^\s*\()(\d+)[\])]\s*(.+)/#), let number = Int(match.1), 1...window.count ~= number else { return nil }
            let line = window.lowerBound + number - 1
            let cells = match.2.split(separator: "|", omittingEmptySubsequences: false).map { cell -> String? in
                cell.contains { $0.isLetter || $0.isNumber } ? cell.trimmingCharacters(in: .whitespaces.union(["–", "-"])) : nil
            }
            guard kind == .task else { return cells.count == 1 ? cells[0].map { Candidate(kind: kind, line: line, text: $0) } : nil }
            guard cells.count >= 2, let text = cells[1] else { return nil }
            return Candidate(kind: kind, line: line, text: text, owner: cells[0], due: cells.count > 2 ? cells[2] : nil)
        }
    }
}
