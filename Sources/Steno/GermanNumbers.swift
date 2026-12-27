import Foundation

/// Schreibt ausgeschriebene Zahlen ab 13 als Ziffern: „zwei tausend acht“ → „2008“. Parakeet schreibt im Deutschen mal so,
/// mal so, und lange Zahlwörter oft noch getrennt. Einzelne „hundert“ und „tausend“ bleiben („tausend Dank“).
enum GermanNumbers {
    static func digits(in text: String) -> String {
        let words = text.components(separatedBy: " ")
        var result: [String] = [], i = 0
        while i < words.count {
            let run = numberWords(in: words, from: i)
            guard !run.isEmpty else {
                result.append(words[i])
                i += 1
                continue
            }
            let before = i > 0 ? words[i - 1].lowercased() : ""
            result += vague.contains(before) ? Array(words[run]) : converted(Array(words[run]), isRange: before == "zwischen")
            i = run.upperBound
        }
        return result.joined(separator: " ")
    }

    /// „ein paar hunderttausend“ bleibt, wie es ist.
    private static let vague: Set = ["paar", "mehrere", "einige", "viele", "wenige"]

    /// Aufeinanderfolgende Zahlwörter, auch mit „und“ dazwischen. Ein Satzzeichen beendet sie.
    private static func numberWords(in words: [String], from start: Int) -> Range<Int> {
        var end = start
        for n in start..<words.count {
            let core = core(words[n])
            guard words[n].hasPrefix(core) else { break }
            if value(core.lowercased()) != nil { end = n + 1 } else if core != "und" || end != n || n == start { break }
            if words[n] != core { break }
        }
        return start..<end
    }

    /// Ganz oder gar nicht: Bleibt ein Zahlwort übrig, war es keine Zahl, sondern eine Aufzählung oder ein Verhörer.
    private static func converted(_ run: [String], isRange: Bool) -> [String] {
        let words = run.map { core($0).lowercased() }, end = run.last!.dropFirst(core(run.last!).count)
        if !isRange || !words.contains("und"), belongTogether(words), let number = value(words.joined()) {
            return number > 12 && words != ["hundert"] && words != ["tausend"] ? [format(number) + end] : run
        }
        // „sechzehn und siebzehn“: zwei Zahlen, beide vollständig.
        guard let und = words.firstIndex(of: "und"), belongTogether(Array(words[..<und])), belongTogether(Array(words[(und + 1)...])),
              value(words[..<und].joined()) != nil, value(words[(und + 1)...].joined()) != nil else { return run }
        return converted(Array(run[..<und]), isRange: false) + ["und"] + converted(Array(run[(und + 1)...]), isRange: false)
    }

    /// „zwei tausend acht“ und „sieben und sechzig“ ja, „fünf zehn“ und „von tausend ein Kunde“ nein.
    private static func belongTogether(_ words: [String]) -> Bool {
        zip(words, words.dropFirst()).allSatisfy { a, b in
            if a == "und" { return tens[b] != nil }
            if b == "und" { return true }
            if a == "ein" || a == "eins" || b == "ein" { return false }
            return ["hundert", "tausend"].contains { a.hasSuffix($0) || b.hasPrefix($0) }
        }
    }

    private static func core(_ word: String) -> String { word.trimmingCharacters(in: .punctuationCharacters) }

    private static let small = ["ein": 1, "eins": 1, "zwei": 2, "zwo": 2, "drei": 3, "vier": 4, "fünf": 5, "sechs": 6, "sieben": 7, "acht": 8,
                                "neun": 9, "zehn": 10, "elf": 11, "zwölf": 12, "dreizehn": 13, "vierzehn": 14, "fünfzehn": 15,
                                "sechzehn": 16, "siebzehn": 17, "achtzehn": 18, "neunzehn": 19]
    private static let tens = ["zwanzig": 20, "dreißig": 30, "dreissig": 30, "vierzig": 40, "fünfzig": 50, "sechzig": 60, "siebzig": 70,
                               "achtzig": 80, "neunzig": 90]

    /// Der Wert eines Zahlworts unter einer Million, sonst nil.
    static func value(_ word: String) -> Int? {
        if let (left, right) = split(word, at: "tausend") {
            guard let left = left.isEmpty ? 1 : belowThousand(left), let right = right.isEmpty ? 0 : belowThousand(right) else { return nil }
            return left * 1000 + right
        }
        return belowThousand(word)
    }

    /// Auch „vierzehnhundert“.
    private static func belowThousand(_ word: String) -> Int? {
        if let (left, right) = split(word, at: "hundert") {
            guard let left = left.isEmpty ? 1 : small[left], let right = right.isEmpty ? 0 : belowHundred(right) else { return nil }
            return left * 100 + right
        }
        return belowHundred(word)
    }

    private static func belowHundred(_ word: String) -> Int? {
        var word = word
        if let number = small[word] ?? tens[word] { return number }
        if word.hasPrefix("und") {  // hundertundeins
            word.removeFirst(3)
            return belowHundred(word)
        }
        guard let (one, ten) = split(word, at: "und"), let one = small[one], one < 10, let ten = tens[ten] else { return nil }
        return ten + one
    }

    private static func split(_ word: String, at separator: String) -> (String, String)? {
        word.range(of: separator).map { (String(word[..<$0.lowerBound]), String(word[$0.upperBound...])) }
    }

    private static func format(_ number: Int) -> String {
        number < 10_000 ? "\(number)" : "\(number / 1000)." + String(format: "%03d", number % 1000)
    }
}
