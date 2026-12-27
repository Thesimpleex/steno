import Foundation

/// Die Zusammenfassung eines Meetings. Jeder Punkt nennt die Stelle in der Mitschrift, auf die er sich stützt.
struct MeetingSummary: Codable, Equatable {
    struct Item: Codable, Equatable {
        var text: String
        /// Beginn des Beitrags, der den Punkt belegt, in Sekunden seit Beginn der Aufnahme.
        var offset: TimeInterval
    }

    struct Task: Codable, Equatable {
        var text: String
        var offset: TimeInterval
        /// Wer es übernimmt; nil, wenn es niemand gesagt hat. „Du“ steht als `isYours`, damit es in jeder Sprache stimmt.
        var owner: String?
        var isYours = false
        /// Bis wann, so wie es gesagt wurde.
        var due: String?

        /// „Anna: Angebot schicken – bis Freitag“
        var line: String {
            let who = isYours ? L("Du") : owner
            let what = who == nil ? text.prefix(1).localizedUppercase + text.dropFirst() : text
            return [who.map { $0 + ": " + what } ?? what, due].compactMap { $0 }.joined(separator: " – ")
        }
    }

    var keyPoints: [Item] = []
    var decisions: [Item] = []
    var tasks: [Task] = []
    /// Beginn der Abschnitte, die sich nicht auswerten ließen.
    var gaps: [TimeInterval]?

    /// „Nicht ausgewertet: ab 12:30, 17:05“
    var note: String? {
        guard let gaps, !gaps.isEmpty else { return nil }
        return String(format: L("Nicht ausgewertet: die Abschnitte ab %@"), gaps.map(MeetingMarkdown.timestamp).joined(separator: ", "))
    }

    var isEmpty: Bool { keyPoints.isEmpty && decisions.isEmpty && tasks.isEmpty }
}
