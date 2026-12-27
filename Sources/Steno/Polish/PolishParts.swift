import Foundation

/// Ein Diktat, zerlegt in Abschnitte aus ganzen Sätzen: solche, zu denen das Sprachmodell gefragt wird, und solche, die schon gut sind.
struct PolishParts {
    struct Section {
        var text: String
        /// Leerraum danach.
        var space: String
        var words: Int
        var needsModel = false
    }

    var sections: [Section] = []
    private let words: Int

    /// So viele Wörter gehen höchstens auf einmal an das Modell, wenn sich dazwischen ein Satzende findet.
    private static let most = 60

    init(_ text: String, language: String, style: PolishStyle) {
        let sentences = Self.sentences(of: text)
        words = sentences.reduce(0) { $0 + $1.words }
        for var sentence in sentences {
            sentence.needsModel = sentence.words >= 4 && PolishMerge.needsModel(sentence.text, language: language, style: style)
            if let last = sections.last, last.needsModel == sentence.needsModel, !last.needsModel || last.words + sentence.words <= Self.most,
               !last.space.contains(where: \.isNewline) {
                sentence.text = last.text + last.space + sentence.text
                sentence.words += last.words
                sections.removeLast()
            }
            sections.append(sentence)
        }
    }

    var text: String { Self.join(sections) }

    private static func join(_ parts: [Section]) -> String {
        parts.map { $0.text + $0.space }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Getrennt wird im Leerraum: Ein schließendes Anführungszeichen bleibt beim alten Satz, ein öffnendes gehört zum neuen.
    private static func sentences(of text: String) -> [Section] {
        let source = Words(text)
        var result = [Section(text: "", space: "", words: 0)]
        for i in source.cores.indices {
            let gap = source.gaps[i]
            if i > 0, source.startsSentence(i), let start = gap.firstIndex(where: \.isWhitespace) {
                let space = gap[start...].prefix(while: \.isWhitespace)
                result[result.count - 1].text += gap[..<start]
                result[result.count - 1].space = String(space)
                result.append(Section(text: gap[space.endIndex...] + source.cores[i], space: "", words: 1))
            } else {
                result[result.count - 1].text += gap + source.cores[i]
                result[result.count - 1].words += 1
            }
        }
        result[result.count - 1].text += source.gaps.last!
        return result
    }

    // MARK: Absätze

    /// Erst ab dieser Länge, und nur, wenn noch keine diktiert wurden.
    var wantsParagraphs: Bool { words >= 80 && !text.contains(where: \.isNewline) }

    /// Die Sätze mit Nummern, für die Frage nach den Absätzen.
    var numbered: String? {
        let sentences = Self.sentences(of: text)
        guard sentences.count >= 4 else { return nil }
        return sentences.enumerated().map { "\($0.offset + 1). \($0.element.text)" }.joined(separator: "\n")
    }

    /// `reply`: eine Zeile je Absatz mit den Nummern seiner Sätze. Unbrauchbare Antworten ändern nichts.
    mutating func breakParagraphs(_ reply: String) {
        var sentences = Self.sentences(of: text)
        let starts = reply.split(whereSeparator: \.isNewline).compactMap { Int($0.prefix(while: \.isNumber)) }
        guard starts.count > 1, starts.first == 1, zip(starts, starts.dropFirst()).allSatisfy({ $0 < $1 }), starts.last! <= sentences.count else { return }
        var last = 1
        for start in starts.dropFirst() + [sentences.count + 1] {
            // Ein Absatz aus zwei kurzen Sätzen zerhackt den Text nur.
            guard sentences[(last - 1)..<(start - 1)].reduce(0, { $0 + $1.words }) >= Self.least else { continue }
            if start <= sentences.count, sentences[(start - 1)...].reduce(0, { $0 + $1.words }) >= Self.least { sentences[start - 2].space = "\n\n" }
            last = start
        }
        sections = sentences
    }

    /// So viele Wörter hat ein Absatz mindestens.
    private static let least = 25
}
