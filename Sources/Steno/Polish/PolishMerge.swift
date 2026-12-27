import Foundation

/// Übernimmt vom Vorschlag des Sprachmodells nur, was beim Glätten erlaubt ist. Alles andere bleibt, wie es gesagt wurde.
///
/// Das Modell schreibt nie selbst in den Text: Die Wörter kommen immer aus dem Original, in ihrer Reihenfolge und Schreibweise.
/// Vom Vorschlag zählen nur Satzzeichen, Absätze und Streichungen – und eine Streichung nur, wenn sich am Original zeigen lässt,
/// dass dort ein Füllwort, eine Doppelung oder ein Versprecher steht. Hinzugefügte und ausgetauschte Wörter fallen weg.
enum PolishMerge {
    /// nil: Der Vorschlag hat mit dem Text zu wenig zu tun, etwa weil das Modell eine diktierte Frage beantwortet hat.
    static func merge(_ original: String, _ proposal: String, language: String, style: PolishStyle) -> String? {
        let source = Words(original), wish = Words(proposal)
        guard !source.cores.isEmpty, !wish.cores.isEmpty else { return nil }
        let match = align(source.keys, wish.keys)
        let spoken = source.cores.filter { !PolishWords.isHesitation($0, language) }
        let found = match.lazy.filter { $0 != nil }.count
        guard Double(found) >= 0.5 * Double(spoken.count), Double(wish.cores.count - found) <= max(2, 0.25 * Double(spoken.count)) else { return nil }

        var deletions = Deletions(source, match, wishCount: wish.cores.count, language: language, style: style)
        let cuts = deletions.approve()
        guard cuts.contains(nil) else { return nil }  // „Ähm.“ – lieber stehen lassen als nichts einfügen
        return assemble(source, cuts: cuts, wish: wish, match: match, style: style)
    }

    /// Was sich ohne Sprachmodell sicher sagen lässt: Zögerlaute und doppelt gesprochene kleine Wörter („ob ob wir“).
    static func tidy(_ original: String, language: String) -> String {
        let source = Words(original)
        var deletions = Deletions(source, language: language)
        let cuts = deletions.approveCertain()
        guard cuts.contains(where: { $0 != nil }), cuts.contains(nil) else { return original }
        return assemble(source, cuts: cuts, wish: Words(""), match: cuts.map { _ in nil }, style: .plain)
    }

    /// Lohnt es sich, das Sprachmodell zu fragen? Ein sauberer Text soll nicht darauf warten.
    static func needsModel(_ text: String, language: String, style: PolishStyle) -> Bool {
        let source = Words(text)
        if style != .chat, source.cores.count >= 80 { return true }  // Absätze
        var sentence = 0
        for i in source.cores.indices {
            sentence = source.startsSentence(i) || !Gap(source.gaps[i]).marks.isEmpty ? 1 : sentence + 1
            if sentence > 16 { return true }  // so lang ohne jedes Satzzeichen
        }
        var deletions = Deletions(source, language: language)
        return deletions.hasCandidates(fillers: style != .chat)
    }

    private static func assemble(_ source: Words, cuts: [Cut?], wish: Words, match: [Int?], style: PolishStyle) -> String {
        var cuts = cuts
        // Klammern und Anführungszeichen auf beiden Seiten einer Streichung: Was davon übrig bliebe, wäre Bruch.
        var i = 0
        while i < cuts.count {
            let end = cuts[i...].firstIndex { $0 == nil } ?? cuts.count
            if end > i, source.gaps[i...end].filter({ Gap($0).hasBrackets }).count > 1 { for k in i..<end { cuts[k] = nil } }
            i = end + 1
        }
        var result = ""
        var last: Int?  // letztes übernommenes Wort
        for i in source.cores.indices where cuts[i] == nil {
            let place = Place(source: source, cuts: cuts, wish: wish, match: match, last: last, next: i, style: style)
            let gap = place.gap()
            result += gap + place.word(after: gap)
            last = i
        }
        let end = Place(source: source, cuts: cuts, wish: wish, match: match, last: last, next: nil, style: style)
        return (result + end.gap()).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Zu jedem Wort des Originals die Stelle im Vorschlag, an der es steht. Wo es mehrere Möglichkeiten gibt, gilt das spätere
    /// Wort: Bei „am Dienstag, nein, am Mittwoch“ ist das erste „am“ gestrichen.
    static func align(_ a: [String], _ b: [String]) -> [Int?] {
        let width = b.count + 1
        var common = [Int32](repeating: 0, count: (a.count + 1) * width)
        for i in a.indices.reversed() {
            for j in b.indices.reversed() {
                common[i * width + j] = a[i] == b[j] ? common[(i + 1) * width + j + 1] + 1
                    : max(common[(i + 1) * width + j], common[i * width + j + 1])
            }
        }
        var match = [Int?](repeating: nil, count: a.count)
        var i = 0, j = 0
        while i < a.count, j < b.count {
            let here = common[i * width + j]
            if common[(i + 1) * width + j] == here {
                i += 1
            } else if a[i] == b[j], common[(i + 1) * width + j + 1] + 1 == here {
                match[i] = j
                i += 1
                j += 1
            } else {
                j += 1
            }
        }
        return match
    }
}

/// Warum ein Wort wegfällt.
private enum Cut { case pause, filler, slip }

/// Wo der Text hingeht, bestimmt, wie viel geglättet wird.
enum PolishStyle: Equatable {
    case mail, chat, plain
}

// MARK: - Wörter und was dazwischen steht

/// Ein Text als Wörter und Zwischenräume: `gaps[i]` steht vor `cores[i]`, `gaps.last` nach dem letzten Wort. Satzzeichen und
/// Anführungszeichen am Rand gehören zum Zwischenraum; „3,5“, „C++“ und „.env“ bleiben ganz.
struct Words {
    private(set) var cores: [String] = []
    private(set) var gaps: [String] = [""]
    /// Zum Vergleichen: klein, ohne Akzente, „ß“ wie „ss“.
    private(set) var keys: [String] = []

    private static let leading = Set("\"„“”«»‚‘'’([{¿¡…")
    private static let trailing = Set(".,;:!?…\"“”„«»‘’')]}")
    private static let loose = leading.union(trailing).union("-–—•")

    init(_ text: String) {
        var rest = text[...]
        while !rest.isEmpty {
            let space = rest.prefix(while: \.isWhitespace)
            gaps[gaps.count - 1] += space
            rest = rest[space.endIndex...]
            let chunk = rest.prefix { !$0.isWhitespace }
            rest = rest[chunk.endIndex...]
            guard !chunk.allSatisfy(Self.loose.contains) else {
                gaps[gaps.count - 1] += chunk
                continue
            }
            let core = chunk.drop(while: Self.leading.contains)
            gaps[gaps.count - 1] += chunk[..<core.startIndex]
            var end = core.endIndex
            while end > core.startIndex, Self.trailing.contains(core[core.index(before: end)]) { end = core.index(before: end) }
            cores.append(String(core[..<end]))
            keys.append(Self.key(core[..<end]))
            gaps.append(String(core[end...]))
        }
    }

    static func key(_ word: some StringProtocol) -> String {
        TextCleanup.fold(String(word).replacingOccurrences(of: "ß", with: "ss").replacingOccurrences(of: "’", with: "'"))
    }

    /// Beginnt mit diesem Wort ein Satz?
    func startsSentence(_ i: Int) -> Bool { i == 0 || (Gap(gaps[i]).endsSentence && !keepsPeriod(i - 1)) }

    /// Der Punkt gehört zum Wort: „Dr. Meyer“, „z. B.“, „am 3. Mai“.
    func keepsPeriod(_ i: Int) -> Bool {
        guard gaps[i + 1].hasPrefix(".") else { return false }
        let core = cores[i]
        if core.contains(".") || PolishWords.abbreviations.contains(keys[i]) || core.count == 1 { return true }
        guard core.allSatisfy(\.isNumber), i + 1 < cores.count else { return false }
        return cores[i + 1].first?.isLowercase == true || PolishWords.weekdaysAndMonths.contains(keys[i + 1])
    }

    func hasDigit(_ i: Int) -> Bool { cores[i].contains(where: \.isNumber) }
    /// Geht nach diesem Wort eine Aufzählung weiter?
    func isListed(_ i: Int) -> Bool { i + 1 < cores.count && (Gap(gaps[i + 1]).marks == "," || PolishWords.conjunctions.contains(keys[i + 1])) }
}

/// Ein Zwischenraum, zerlegt.
struct Gap: Equatable {
    /// . , ; : ! ? …
    let marks: String
    /// Anführungszeichen, Klammern, Gedankenstriche.
    let other: String
    let newlines: Int

    init(_ text: String) {
        marks = text.replacingOccurrences(of: "...", with: "…").filter { ".,;:!?…".contains($0) }
        other = String(text.compactMap { character -> Character? in
            switch character {
            case "\"", "„", "“", "”", "«", "»": return "\""
            case "'", "‚", "‘", "’": return "'"
            case "–", "—", "-": return "-"
            case "(", ")", "[", "]", "{", "}", "•", "¿", "¡": return character
            default: return nil
            }
        })
        newlines = text.filter(\.isNewline).count
    }

    var hasBrackets: Bool { other.contains { $0 != "-" } }
    var endsSentence: Bool { marks.contains { ".!?…".contains($0) } || newlines > 0 }
}

/// Die Stelle zwischen zwei übernommenen Wörtern: Welcher Zwischenraum gilt, der des Modells oder der alte?
private struct Place {
    let source: Words
    let cuts: [Cut?]
    let wish: Words
    let match: [Int?]
    /// nil am Anfang des Texts.
    let last: Int?
    /// nil am Ende.
    let next: Int?
    let style: PolishStyle

    private var originals: ArraySlice<String> { source.gaps[(last.map { $0 + 1 } ?? 0)...(next ?? source.cores.count)] }
    private var untouched: Bool { originals.count == 1 }

    /// Der Zwischenraum des Modells, falls beide Wörter bei ihm genauso nebeneinander stehen.
    private var proposed: String? {
        switch (last.map { match[$0] }, next.map { match[$0] }) {
        case (nil, .some(.some(0))): return wish.gaps[0]
        case (.some(.some(wish.cores.count - 1)), nil): return wish.gaps[wish.cores.count]
        case (.some(.some(let a)), .some(.some(let b))) where b == a + 1: return wish.gaps[b]
        default: return nil
        }
    }

    /// Was gesprochen wurde, hat schon Satzzeichen von Whisper, und die stimmen meist. Vom Modell kommen deshalb nur welche dazu, wo
    /// keine standen oder wo gerade etwas wegfiel.
    func gap() -> String {
        let old = fallback
        guard let proposed, let last else { return old }  // vor dem ersten Wort steht höchstens ein Anführungszeichen
        let spoken = Gap(originals.joined()), wanted = Gap(proposed)
        guard wanted.other == spoken.other else { return old }
        guard let next else { return end(old, wanted, spoken) }

        let kept = Gap(old)
        if kept.newlines > 0 { return old }  // ein diktierter Absatz bleibt
        let breaks = wanted.newlines > 0 && style != .chat ? String(repeating: "\n", count: min(2, wanted.newlines)) : nil
        if kept.marks.contains(where: { ".?!:;".contains($0) }) || (untouched && kept.marks.contains(",")) {
            // Whisper macht aus einem langen Satz manchmal zwei („Das ist gut. Weil wir …“).
            if kept.marks == ".", ["", ","].contains(wanted.marks), wanted.newlines == 0, canLowercase(next), !source.keepsPeriod(last), !source.hasDigit(last),
               PolishWords.continuations.contains(source.keys[next]), !hasNegation(before: last) {
                return wanted.marks + " "
            }
            guard let breaks, kept.endsSentence, !source.keepsPeriod(last) else { return old }
            return old.trimmingCharacters(in: .whitespacesAndNewlines) + breaks
        }
        let mark = wanted.marks == "!" ? "." : wanted.marks
        guard mark != "", mark != "…" else { return untouched ? old : " " }
        guard mark.count == 1, !(source.hasDigit(last) && source.hasDigit(next)) else { return old }
        // „hängen nicht laufen lassen“: Wohin die Verneinung gehört, weiß nur, wer es gesagt hat.
        if PolishWords.scoped.contains(source.keys[next]) || (PolishWords.scoped.contains(source.keys[last]) && !PolishWords.subjects.contains(source.keys[next])) { return old }
        if mark == "?", !asks(until: last) { return old }
        if ".?".contains(mark) {
            // „in Kapitel 3 steht“ bekommt keinen Punkt, und aus „sie“ soll am Satzanfang kein „Sie“ werden.
            let small = source.cores[next].first?.isLowercase == true
            if small, source.hasDigit(last) || PolishWords.addressing.contains(source.keys[next]) || PolishWords.clauses.contains(source.keys[next]) { return old }
        }
        if !wanted.other.isEmpty { return proposed.replacingOccurrences(of: "\n", with: " ") }
        return mark + (".?:".contains(mark) ? breaks ?? " " : " ")
    }

    /// Wie der Satz bis hierher gebaut ist: eine Frage? Aus „du kommst morgen auch mit“ macht das Modell sonst eine.
    private func asks(until last: Int) -> Bool {
        let start = sentenceStart(of: last)
        if PolishWords.questionStarts.contains(source.keys[start]) { return true }
        return start < last && PolishWords.pronouns.contains(source.keys[start + 1]) && !PolishWords.pronouns.contains(source.keys[start])
            && !PolishWords.lowercased.subtracting(PolishWords.unfinished).contains(source.keys[start])
    }

    private func hasNegation(before last: Int) -> Bool {
        (sentenceStart(of: last)...last).contains { PolishWords.negations.contains(source.keys[$0]) }
    }

    /// Das erste Wort des Satzes, auch wenn das Satzende nur vom Modell kommt.
    private func sentenceStart(of last: Int) -> Int {
        var start = last
        while start > 0, !source.startsSentence(start) {
            if cuts[start] == nil, let here = match[start], here > 0, Gap(wish.gaps[here]).marks.contains(where: { ".?!:…".contains($0) }) { break }
            start -= 1
        }
        while start < last, cuts[start] != nil { start += 1 }
        return start
    }

    private func end(_ old: String, _ wanted: Gap, _ spoken: Gap) -> String {
        guard Gap(old).marks.isEmpty, wanted.marks == ".", wanted.other.isEmpty else { return old }
        // Ein Suchbegriff oder eine Chat-Zeile ohne Punkt soll keinen bekommen.
        return style == .chat || source.cores.count < 8 ? old : "."
    }

    /// Ohne brauchbaren Vorschlag: der alte Zwischenraum. Fiel dazwischen etwas weg, das Satzende, falls eins dabei war, sonst
    /// das Komma – aber nicht die Kommas, die nur das Weggefallene einrahmten („das, äh, Projekt“).
    private var fallback: String {
        if untouched { return originals.first! }
        // „neue Zeile, äh, …“: Ein diktierter Umbruch oder Aufzählungsstrich bleibt.
        if let line = originals.first(where: { Gap($0).newlines > 0 }) { return line }
        let bracket = originals.first { Gap($0).hasBrackets }
        guard let last else { return bracket ?? (originals.first!.hasPrefix("- ") ? "- " : "") }
        // Bei einem Versprecher („am 12., Quatsch, am 19.“) gilt, was vor dem Verworfenen stand.
        let slip = (last + 1..<(next ?? source.cores.count)).first { cuts[$0] == .slip }
        let relevant = slip.map { originals.prefix($0 - last) } ?? originals
        if let ending = relevant.first(where: { Gap($0).marks.contains { "?!".contains($0) } })
            ?? relevant.first(where: { Gap($0).marks.contains { ".:;".contains($0) } }) { return ending }
        if let bracket { return bracket }
        guard let next else { return "" }
        let before = Gap(originals.first!).marks == ",", after = Gap(relevant.last!).marks == ","
        if slip == last + 1 { return before ? ", " : " " }
        guard before, after else { return before || after ? ", " : " " }
        // „Anna, äh, Tom und Peter“
        if source.isListed(next), !PolishWords.joins(source.keys[last]), !PolishWords.joins(source.keys[next]) { return ", " }
        // „5 Euro, hm, 6 Euro“
        if source.hasDigit(next), last > 0, source.hasDigit(last - 1) { return ", " }
        // „Second, um, please“: Ein kurzer Auftakt behält sein Komma.
        let opening = source.startsSentence(last) || (last > 0 && source.startsSentence(last - 1))
        let full = !PolishWords.joins(source.keys[last])
        // „solo el del oeste, o sea, el nuevo“: Was ein Füllwort einleitet, ist ein Nachtrag.
        if full, cuts[last + 1..<next].contains(.filler) { return ", " }
        return PolishWords.clauses.contains(source.keys[next]) || (full && (opening || PolishWords.clauseStarts.contains(source.keys[next]))) ? ", " : " "
    }

    private func canLowercase(_ i: Int) -> Bool {
        PolishWords.lowercased.contains(source.keys[i]) && match[i].map { wish.cores[$0].first?.isLowercase == true } == true
    }

    /// Das nächste Wort, groß am Satzanfang. Sonst bleibt es, wie es war.
    func word(after gap: String) -> String {
        guard let next else { return "" }
        let word = source.cores[next]
        let starts = last.map { Gap(gap).endsSentence && Gap(gap).marks != "," && !(source.keepsPeriod($0) && gap.hasPrefix(".")) } ?? true
        let started = source.startsSentence(next)
        let isWord = TextCleanup.fold(word).contains { "aeiouy".contains($0) }  // nicht „npm“
        if starts, !started, isWord, word.allSatisfy({ $0.isLowercase || $0 == "'" || $0 == "’" || $0 == "-" }) {
            // Wer klein anfängt, schreibt klein: Dann bleibt auch der neue Satzanfang klein.
            let before = last.map { $0 + 1 } ?? 0
            let small = source.cores[before].first?.isLowercase == true && source.startsSentence(before)
            return small ? word : word.prefix(1).uppercased() + word.dropFirst()
        }
        if !starts, started, canLowercase(next) { return word.prefix(1).lowercased() + word.dropFirst() }
        return word
    }
}

// MARK: - Streichungen

/// Prüft am Original, welche der gewünschten Streichungen erlaubt sind.
private struct Deletions {
    private let source: Words
    private let keys: [String]
    private let language: String
    private let style: PolishStyle
    /// Fehlt im Vorschlag, ohne dass dort etwas anderes steht.
    private var wanted: [Bool]
    private var cuts: [Cut?]

    init(_ source: Words, _ match: [Int?], wishCount: Int, language: String, style: PolishStyle) {
        self.source = source
        self.language = language
        self.style = style
        keys = source.keys
        wanted = match.map { $0 == nil }
        cuts = match.map { _ in nil }
        // Steht an der Stelle etwas Neues, wurde ausgetauscht statt gestrichen: Dann bleibt das Gesagte.
        var before = -1, start = 0
        for i in 0...match.count {
            guard let here = i < match.count ? match[i] : wishCount else { continue }
            if here != before + 1 { for k in start..<i { wanted[k] = false } }
            before = here
            start = i + 1
        }
    }

    init(_ source: Words, language: String) {
        self.init(source, source.keys.map { _ in nil }, wishCount: 0, language: language, style: .plain)
    }

    mutating func approve() -> [Cut?] {
        for i in keys.indices where isPause(i) || (wanted[i] && PolishWords.isPause(keys[i], language) && source.cores[i].contains(where: \.isLowercase)
            && !Gap(source.gaps[i + 1]).marks.contains(where: { "?!".contains($0) })) { cuts[i] = .pause }
        if style != .chat { removeFillers() }  // im Chat gehören sie zum Ton
        var i = 0
        while i < keys.count {
            guard wanted[i], cuts[i] == nil else { i += 1; continue }
            var run = [i]
            var next = i + 1
            while next < keys.count, wanted[next] || cuts[next] != nil {
                if cuts[next] == nil { run.append(next) }
                next += 1
            }
            // Reicht die Streichung weiter, als sich begründen lässt, zählt nur der Teil direkt vor dem nächsten Wort.
            for start in run.indices {
                let part = Array(run[start...])
                guard isRepeated(part, before: next) || isRepaired(part, before: next) || isRestarted(part, before: next) else { continue }
                part.forEach { cuts[$0] = .slip }
                break
            }
            i = next
        }
        removeCorrections(agreed: true)
        return cuts
    }

    /// Was auch ohne Vorschlag des Modells feststeht.
    mutating func approveCertain() -> [Cut?] {
        for i in keys.indices where isPause(i) { cuts[i] = .pause }
        removeCorrections(agreed: false)
        for i in keys.indices where cuts[i] == nil {
            for length in 1...4 {
                let run = following(i, length)
                // „den Eingang, den Eingang“ – aber nicht „wenn du reinkommst, komm rein“ und nicht „schnell, schnell“.
                // Mit einem Zögerlaut dazwischen („möchte aber, äh, möchte aber“) sind auch größere Wörter ein neuer Anlauf.
                guard run.count == length, PolishWords.joins(keys[run[0]]) || cuts[safe: run.last! + 1] == .some(.pause),
                      isRepeated(run, before: run.last! + 1, agreed: false) else { continue }
                run.forEach { cuts[$0] = .slip }
                break
            }
        }
        return cuts
    }

    /// „um vier, nein, um fünf“ und „jeudi à 14 heures, pardon, vendredi à 14 heures“: Vor und nach der Korrektur steht dasselbe, nur
    /// eine Zahl, ein Tag oder ein Name ist anders. Dann steht auch ohne Vorschlag des Modells fest, was gelten soll.
    /// `agreed`: Das Modell hat den Text gesehen; ob es dieselbe Stelle streicht, steht in `wanted`.
    private mutating func removeCorrections(agreed: Bool) {
        let markers = PolishWords.repairs(language).filter { marker in keys.contains(marker[0]) }
        guard !markers.isEmpty else { return }
        var spoken = keys.indices.filter { cuts[$0] == nil }
        var position = 1
        while position < spoken.count {
            for marker in markers where position + marker.count < spoken.count {
                let middle = spoken[position..<(position + marker.count)]
                let isAgreed = agreed && middle.allSatisfy { wanted[$0] }
                guard zip(middle, marker).allSatisfy({ keys[$0] == $1 }), isAnnounced(marker, at: Array(middle), agreed: isAgreed),
                      let length = (1...6).first(where: { length in
                    guard length <= position, position + marker.count + length <= spoken.count else { return false }
                    let old = Array(spoken[(position - length)..<position]), new = Array(spoken[(position + marker.count)...].prefix(length))
                    let clear = PolishWords.announcement(marker, agreed: true) == .alone && isEnclosed(middle.first!, marker.count)
                    return isJoined(old + middle + new.prefix(1)) && !isNegated(old) && isParallel(old, new, names: clear && length > 1) && isSettled(old, marker, new)
                }) else { continue }
                spoken[(position - length)..<(position + marker.count)].forEach { cuts[$0] = .slip }
                spoken.removeSubrange((position - length)..<(position + marker.count))
                position -= length
                break
            }
            position += 1
        }
    }

    /// Ist die Korrektur so deutlich angesagt, wie dieses Wort es braucht?
    private func isAnnounced(_ marker: [String], at place: [Int], agreed: Bool) -> Bool {
        let before = Gap(source.gaps[place.first!]), after = Gap(source.gaps[place.last! + 1])
        func hasBreak(_ gap: Gap) -> Bool { gap.marks.contains { ",;…".contains($0) } || gap.other.contains("-") }
        // „Opus 27, No. 2“
        guard !after.marks.contains(where: { ".:?".contains($0) }) else { return false }
        switch PolishWords.announcement(marker, agreed: agreed) {
        case .alone: return true
        case .after: return hasBreak(before)
        case .enclosed: return hasBreak(before) && hasBreak(after)
        }
    }

    /// Steht das Neue wirklich an der Stelle des Alten? „um drei, Moment, zwei Leute fehlen noch“ verbessert keine Uhrzeit.
    private func isSettled(_ old: [Int], _ marker: [String], _ new: [Int]) -> Bool {
        let after = new.last! + 1
        if after < keys.count, Gap(source.gaps[after]).marks.isEmpty {
            // „…, nein, am Dienstag auch nicht“
            if ["auch", "ebenfalls", "either", "neither", "aussi", "anche", "tampoco", "tambien"].contains(keys[after]) { return false }
            // „Wir treffen uns um drei, sorry, um vier habe ich keine Zeit“: Hier fängt ein neuer Satz an.
            let begins = PolishWords.verbs.contains(keys[after]) || PolishWords.subjects.contains(keys[after]) || PolishWords.pronouns.contains(keys[after])
            if begins, !source.startsSentence(old[0]) { return false }
        }
        if old.count > 1, keys[old[0]] == keys[new[0]] { return true }
        guard after < keys.count, Gap(source.gaps[after]).marks.isEmpty, !PolishWords.measures.contains(keys[after]) else { return true }
        // „Wir brauchen drei, nein, vier Stühle“ – aber mit „um“ davor gehört die neue Zahl schon zum nächsten Satz.
        let isBound = old[0] > 0 && PolishWords.small.contains(keys[old[0] - 1])
        return !PolishWords.isVague(marker) && !(isBound && !PolishWords.joins(keys[after]))
    }

    private func isParallel(_ old: [Int], _ new: [Int], names: Bool) -> Bool {
        var changed = false
        for (a, b) in zip(old, new) where keys[a] != keys[b] {
            guard let kind = kind(a), kind == self.kind(b), names || kind != .name else { return false }
            changed = true
        }
        return changed
    }

    /// „nicht am Dienstag, nein, am Mittwoch“: Ohne den Dienstag bezöge sich das „nicht“ auf den Mittwoch.
    private func isNegated(_ old: [Int]) -> Bool {
        let ahead = (0..<old[0]).reversed().prefix { !source.startsSentence($0 + 1) }
        return (old + ahead).contains { PolishWords.negations.contains(keys[$0]) }
    }

    /// Ein Zögerlaut. „um“ ist im Englischen einer, im Deutschen ein Wort – auch in einem deutschen Satz mitten im englischen Text.
    private func isPause(_ i: Int) -> Bool {
        let core = source.cores[i], after = Gap(source.gaps[i + 1])
        // „Hm?“ und „¿eh?“ fragen etwas, „ÖH“ und „ER“ sind Abkürzungen.
        guard !after.marks.contains(where: { "?!".contains($0) }), !(core.count > 1 && core.allSatisfy(\.isUppercase)) else { return false }
        if i > 0, i + 1 < keys.count {
            // „Es kostet 5, äh, 50 Euro“: Ohne den Zögerlaut stünde da eine andere Zahl. „Kapitel 3, äh, 5 und 7“ zählt nur auf.
            func isNumber(_ i: Int) -> Bool { source.hasDigit(i) || PolishWords.isNumber(keys[i]) }
            if isNumber(i - 1), isNumber(i + 1), !source.isListed(i + 1) { return false }
        }
        // „in cm, mm, km“, „Sag nicht so oft ähm.“
        if keys[i] == "mm", [i - 1, i + 1].contains(where: { keys.indices.contains($0) && (PolishWords.units.contains(keys[$0]) || source.hasDigit($0)) }) { return false }
        if i > 0, after.endsSentence, Gap(source.gaps[i]).marks.isEmpty { return false }
        if PolishWords.isHesitation(core, language) {
            guard core.first!.isUppercase else { return true }
            // „Frau Ehm“, „Herr Öhm“, „Umm Kulthum“
            let isPlain = ["ah", "ahm", "ahh", "ahhm", "uh", "uhm", "euh", "hmm"].contains(keys[i])
            if source.startsSentence(i) { return isPlain || !after.marks.isEmpty }
            return isPlain && isEnclosed(i, 1)
        }
        guard keys[i] == "um" || PolishWords.isPause(keys[i], language) else { return false }
        if isEnclosed(i, 1) { return true }
        guard core == "um" || (keys[i] == "um" && source.startsSentence(i)), language == "en" else { return false }  // „Mingus Ah Um“
        let around = source.cores[max(0, i - 3)..<min(keys.count, i + 4)].joined(separator: " ")
        return TextPolish.language(of: around, setting: "en") == "en"
    }

    /// Zwischen Satzzeichen, oder zwischen einem Satzzeichen und dem Anfang oder Ende.
    private func isEnclosed(_ i: Int, _ count: Int) -> Bool {
        (i == 0 || !Gap(source.gaps[i]).marks.isEmpty) && !Gap(source.gaps[i + count]).marks.isEmpty
    }

    /// Steht irgendwo etwas, das ein Füllwort oder Versprecher sein könnte?
    mutating func hasCandidates(fillers: Bool) -> Bool {
        if keys.contains(where: { PolishWords.isPause($0, language) }) { return true }
        if fillers {
            removeFillers()
            if cuts.contains(where: { $0 != nil }) { return true }
        }
        let markers = PolishWords.repairs(language)
        return keys.indices.contains { i in
            // Dasselbe Wort kurz danach noch einmal, oder „…, nein, …“.
            let again = (1...4).contains { i + $0 < keys.count && keys[i + $0] == keys[i] && isJoined(Array(i...(i + $0))) && ($0 == 1 || hasPause(i + 1, i + $0)) }
            return again && !PolishWords.doubles.contains(keys[i]) || i > 0 && !Gap(source.gaps[i]).marks.isEmpty && !source.startsSentence(i)
                && markers.contains { i + $0.count < keys.count && Array(keys[i..<(i + $0.count)]) == $0 }
        }
    }

    private func hasPause(_ from: Int, _ to: Int) -> Bool { (from...to).contains { !Gap(source.gaps[$0]).marks.isEmpty } }

    // MARK: Füllwörter

    private mutating func removeFillers() {
        let fillers = PolishWords.fillers(language)
        for i in keys.indices where wanted[i] && cuts[i] == nil {
            for filler in fillers.opening + fillers.apart + fillers.anywhere where matches(filler, at: i) {
                let end = i + filler.count
                var before = i, after = end
                while before > 0, cuts[before - 1] != nil { before -= 1 }
                while after < keys.count, cuts[after] != nil { after += 1 }
                let starts = source.startsSentence(before)
                let opens = starts || (before...i).contains { !Gap(source.gaps[$0]).marks.isEmpty }
                let closes = after == keys.count || (end...after).contains { !Gap(source.gaps[$0]).marks.isEmpty }
                // „So we can finish on time“, „Vale la pena“
                let isFree = closes || !["so", "vale", "gut", "well", "bon"].contains(filler[0]) && PolishWords.subjects.contains(keys[after])
                guard fillers.opening.contains(filler) ? starts && isFree
                        : fillers.anywhere.contains(filler) ? !starts || closes : opens && closes else { continue }
                // „Er macht halt an der Grenze“, „der Halt an der Grenze“
                // „Rufen Sie nur einmal halt, nicht dreimal“: Am Ende eines Teilsatzes ist es kein Füllwort.
                if filler == ["halt"], closes && !opens { continue }
                if filler == ["halt"], source.cores[i] != "halt" || keys[max(0, i - 6)..<i].contains(where: PolishWords.makes.contains) || (i > 0 && ["bitte", "zu"].contains(keys[i - 1])) { continue }
                // „5.600 ohne Steuer, also 6.776“ rechnet vor, und bei „Das passt, ne?“ würde aus der Aussage eine Frage.
                if !starts, Gap(source.gaps[end]).marks.contains("?") || (after < keys.count && source.hasDigit(after)) { continue }
                for k in i..<end { cuts[k] = .filler }
                break
            }
        }
    }

    private func matches(_ words: [String], at i: Int) -> Bool {
        i + words.count <= keys.count && words.indices.allSatisfy { keys[i + $0] == words[$0] && wanted[i + $0] }
    }

    // MARK: Doppelungen und Versprecher

    private func following(_ i: Int, _ count: Int) -> [Int] {
        Array((i..<max(i, keys.count)).lazy.filter { cuts[$0] == nil }.prefix(count))
    }

    /// „ob ob wir“, „ich habe ich habe“: Das Gestrichene steht gleich danach noch einmal.
    /// `agreed`: Das Modell würde es auch streichen.
    private func isRepeated(_ run: [Int], before next: Int, agreed: Bool = true) -> Bool {
        let after = following(next, run.count)
        guard isJoined(run + after.prefix(1)) else { return false }
        // Mit Akzenten verglichen: „schon schön“, „il y a à peu près“.
        let all = (run + after).map { source.cores[$0].lowercased().replacingOccurrences(of: "’", with: "'") }
        // „Tag und Tag und Nacht“, „bit by bit by bit“; „nueve uno uno“
        if run.count > 1, let before = (0..<run[0]).last(where: { cuts[$0] == nil }), keys[before] == keys[run.last!] { return false }
        if run.count > 1, after.count == run.count, following(after.last! + 1, 1).first.map({ keys[$0] }) == keys[run[0]] { return false }  // „On and on and on“
        if run.count > 1, run.contains(where: { source.cores[$0].count == 1 && source.cores[$0].first?.isUppercase == true && keys[$0] != "i" }) { return false }  // „A wie Anton“
        if run.contains(where: { PolishWords.isNumber(keys[$0]) || ["uno", "un"].contains(keys[$0]) && run.count == 1 }) { return false }
        // Nur ganze Wiederholungen: „Que sí, que“ vor „sí, que ya voy“ ließe einen halben Ausruf übrig.
        for period in 1...run.count where all.count >= run.count + period && run.count % period == 0 {
            guard run.indices.allSatisfy({ all[$0] == all[$0 + period] }) else { continue }
            if period == 1, run.count == 1, isNamePart(run[0], after[0]) { return false }
            // „Plan A, a simple one“, „le groupe A a gagné“: Nur am Satzanfang darf das erste groß sein.
            if period == 1, source.cores[run[0]].first?.isUppercase != source.cores[after[0]].first?.isUppercase, !source.startsSentence(run[0]) { return false }
            let stutter = language == "en" && ["is", "that", "had", "do"].contains(all[0]) && Gap(source.gaps[run[0] + 1]).marks == ","
            // „così così“, „casi casi“ und „K E T T L E W O O D“ sollen doppelt sein.
            // „am Montag, äh, Montag früh“: Das Zögern verrät den neuen Anlauf.
            let hesitated = period == run.count && cuts[run[0]..<after[0]].contains(.pause) && !PolishWords.isNumber(all[0])
            if period == 1, !PolishWords.joins(keys[run[0]]) && !PolishWords.negations.contains(all[0]) && !hesitated || isSpelled(run[0]) { return false }
            if period == 1, PolishWords.doubles.contains(keys[run[0]]) && !stutter && !hesitated || keys[safe: after[0] + 1] == "selbst" { return false }
            if period == 1, !hesitated, !stutter {
                let isStutter = PolishWords.isStutter(all[0], language)
                guard agreed || isStutter else { return false }
                // „Ich schlage vor, vor dem Termin“, „Du kommst nicht, nicht wahr?“: Mit Komma dazwischen nur am Anfang eines Teilsatzes.
                let isSplit = run.contains { !Gap(source.gaps[$0 + 1]).marks.isEmpty }
                let opens = source.startsSentence(run[0]) || !Gap(source.gaps[run[0]]).marks.isEmpty || PolishWords.connectors.contains(keys[run[0] - 1])
                if isSplit || !agreed, run.count > 1 { return false }  // „und, und, und“
                if isSplit, !opens, !PolishWords.isOpenEnded(all[0], language) { return false }
                // „Mais elle, elle ne vient pas“ betont.
                if !agreed, PolishWords.subjectStutters.contains(all[0]), !opens || (isSplit && language == "fr") { return false }
                let around = [(0..<run[0]).last { cuts[$0] == nil }, following(after.last! + 1, 1).first]
                if around.contains(where: { $0.map { keys[$0] } == keys[run[0]] }) { return false }
            }
            // „Come in, come in, sit down“: Was zweimal für sich steht, ist so gemeint.
            let answers = ["si", "no", "ja", "nein", "oui", "non", "yes"].contains(keys[run.last!])  // „Que sí, que sí, que ya voy“
            let phrase = (!PolishWords.joins(keys[run[0]]) || answers) && !hesitated && after.count == run.count
            if phrase, [run.last! + 1, after.last! + 1].allSatisfy({ !Gap(source.gaps[$0]).marks.isEmpty }) { return false }
            // „Eins, zwei, eins, zwei“ und „Komm! Komm!“ sind keine Versehen.
            return !run.contains { source.hasDigit($0) || Gap(source.gaps[$0 + 1]).marks.contains(where: { "!?".contains($0) }) }
        }
        // „Prä- Präsentation“: abgebrochen und neu angesetzt.
        if run.count == 1, let first = after.first, keys[run[0]].hasSuffix("-") {
            let stem = keys[run[0]].dropLast()
            return !stem.isEmpty && keys[first].hasPrefix(stem)
        }
        return false
    }

    /// „une biographie de de Gaulle“, „il progetto di Di Stefano“
    private func isNamePart(_ first: Int, _ second: Int) -> Bool {
        if source.cores[second].first?.isUppercase == true, source.cores[first].first?.isUppercase != true { return true }
        var next = second + 1
        while next < keys.count, ["der", "den", "la", "las", "los", "le"].contains(keys[next]), source.cores[next].first?.isLowercase == true { next += 1 }  // „von von der Leyen“
        return ["de", "di", "du", "da", "del", "della", "von", "van", "le", "la", "el", "al"].contains(keys[first]) && Gap(source.gaps[first + 1]).marks.isEmpty
            && cuts[first..<second].allSatisfy { $0 == nil } && next < keys.count && source.cores[next].first?.isUppercase == true
    }

    /// Buchstabiert: ein einzelner Buchstabe neben einem anderen.
    private func isSpelled(_ i: Int) -> Bool {
        guard source.cores[i].count == 1, source.cores[i].first?.isUppercase == true else { return false }
        return [i - 1, i + 1, i + 2].contains { keys.indices.contains($0) && keys[$0].count == 1 && keys[$0] != keys[i] }
    }

    /// „das Auto von Tom, nein, das von Anna“: angesagte Korrektur, bei der sich Altes und Neues weniger genau entsprechen.
    private func isRepaired(_ run: [Int], before next: Int) -> Bool {
        for marker in PolishWords.repairs(language) where run.count > marker.count {
            let split = run.count - marker.count
            guard run[split...].map({ keys[$0] }) == marker, isJoined(run + following(next, 1)) else { continue }
            let old = Array(run[..<split]), new = following(next, old.count + 2)
            guard old.count <= 6, !new.isEmpty, isAnnounced(marker, at: Array(run[split...]), agreed: true), !isNegated(old) else { continue }
            let sameStart = keys[old[0]] == keys[new[0]]
            guard let kind = kind(old.last!) else { return sameStart && 2...4 ~= old.count }
            // „Danke an Tom, sorry an Anna“
            if kind == .name, PolishWords.announcement(marker, agreed: true) == .alone, !isEnclosed(run[split], marker.count) { return false }
            guard isSettled(old, marker, Array(new.prefix(old.count))) else { return false }
            // „am Dienstag, nein, am Dienstag geht es nicht“ verbessert nichts.
            let candidates = old.count == 1 ? Array(new.prefix(1)) : new
            return (sameStart || old.count == 1) && candidates.contains { self.kind($0) == kind && keys[$0] != keys[old.last!] }
        }
        return false
    }

    /// „wir sollten, wir müssen“: ohne Ansage neu angesetzt. Nur, wenn dabei nichts als kleine Wörter verloren geht.
    private func isRestarted(_ run: [Int], before next: Int) -> Bool {
        guard 2...4 ~= run.count, let first = following(next, 1).first, keys[run[0]] == keys[first], isJoined(run + [first]) else { return false }
        // „If you can, you should“: Davor hängt noch etwas daran.
        let opens = source.startsSentence(run[0]) || !Gap(source.gaps[run[0]]).marks.isEmpty || PolishWords.connectors.contains(keys[run[0] - 1])
        guard opens, PolishWords.unfinished.contains(keys[run.last!]) else { return false }
        return run.allSatisfy { PolishWords.small.contains(keys[$0]) && !source.hasDigit($0) && !PolishWords.negations.contains(keys[$0]) }
    }

    /// Alles in einem Satz, auch das schon Gestrichene dazwischen.
    private func isJoined(_ words: [Int]) -> Bool {
        guard let first = words.first, let last = words.last, first < last else { return true }
        return (first + 1...last).allSatisfy { !source.startsSentence($0) }
    }

    private enum Kind { case number, day, name }

    private func kind(_ i: Int) -> Kind? {
        if source.hasDigit(i) || PolishWords.isNumber(keys[i]) { return .number }
        if PolishWords.weekdaysAndMonths.contains(keys[i]) { return .day }
        return source.cores[i].first?.isUppercase == true && !source.startsSentence(i) && !PolishWords.small.contains(keys[i]) ? .name : nil
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
