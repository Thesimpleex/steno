import Foundation

/// Macht aus immer neuen Fassungen derselben Aufnahme einen Text, dessen Anfang stehen bleibt. Gesichert ist ein Wort,
/// wenn zwei Fassungen nacheinander es gleich haben und schon mehrere Wörter danach kommen – so lange kann sich durch
/// das, was folgt, noch etwas ändern.
struct LiveTranscript {
    var text: LiveText {
        LiveText(confirmed: confirmed.joined(separator: " "), tentative: tail.joined(separator: " "))
    }

    private var confirmed: [String] = []
    private var tail: [String] = []
    private static let undecided = 3  // so viele Wörter am Ende bleiben vorläufig

    mutating func update(_ version: String) {
        let words = version.split(whereSeparator: \.isWhitespace).map(String.init)
        let new = Array(words[continuation(in: words)...])
        let agreed = zip(new, tail).prefix { $0 == $1 }.count
        let certain = max(0, min(agreed, new.count - Self.undecided))
        confirmed += new[..<certain]
        tail = Array(new[certain...])
    }

    /// Wo in der neuen Fassung das Gesicherte aufhört. Meist nach genauso vielen Wörtern – fasst sie am Anfang Wörter
    /// anders zusammen, ist es dort, wo die zuletzt gesicherten stehen.
    private func continuation(in words: [String]) -> Int {
        let count = confirmed.count
        guard count > 0 else { return 0 }
        let last = confirmed.suffix(3).map(Self.key)
        var best = (matches: 0, index: min(count, words.count))
        for shift in (0...30).map({ $0 % 2 == 0 ? $0 / 2 : -($0 + 1) / 2 }) {  // 0, -1, 1, -2, 2 …
            let index = count + shift
            guard index >= last.count, index <= words.count else { continue }
            let matches = zip(words[(index - last.count)..<index].map(Self.key), last).filter { $0 == $1 }.count
            // Weiter weg muss alles stimmen, sonst wäre es nur ein ähnliches Wort.
            if matches > best.matches, abs(shift) <= 3 || matches == last.count { best = (matches, index) }
        }
        return best.index
    }

    private static func key(_ word: String) -> String { word.lowercased().filter { $0.isLetter || $0.isNumber } }
}
