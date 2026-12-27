import Foundation
import NaturalLanguage

/// Prüft einen Punkt des Modells an der Mitschrift.
struct SummaryEvidence {
    private let lines: [MeetingSummarizer.Line]
    private let prompt: SummaryPrompt
    /// Die Wortstämme jedes Beitrags.
    private let stems: [Set<String>]
    private let numbers: [Set<String>]
    private let spelled: [String: String]
    private let negations: Set<String>
    var log: (String) -> Void = { _ in }
    /// Wie selten ein Wort oder eine Zahl in dieser Mitschrift ist.
    private let rarity: [String: Double]

    init(_ lines: [MeetingSummarizer.Line], language: String, prompt: SummaryPrompt) {
        self.lines = lines
        self.prompt = prompt
        let spelled = Self.spelledNumbers(language)
        self.spelled = spelled
        // „No“ und „non“ verneinen nur in manchen Sprachen einen Satz, „Mai“ ist im Deutschen ein Monat, „personne“ meist ein Mensch.
        negations = PolishWords.negations.subtracting(["no", "non", "nein", "ne", "mai", "personne", "ohne", "without", "sans", "senza", "sin"])
            .union(["en": ["no"], "es": ["no"], "it": ["non", "mai"]][language] ?? [])
        stems = lines.map { Self.stems($0.text) }
        numbers = lines.map { Self.numbers($0.text, spelled) }
        var counts: [String: Double] = [:]
        for i in lines.indices { stems[i].union(numbers[i]).forEach { counts[$0, default: 0] += 1 } }
        let total = Double(lines.count)
        rarity = counts.mapValues { log2(total / $0) * 0.7 }
    }

    /// Mit der Stelle, die ihn am besten belegt. nil: An der genannten Stelle steht das nicht.
    func prove(_ item: MeetingSummarizer.Candidate) -> MeetingSummarizer.Candidate? {
        let words = Self.stems(item.text), figures = Self.numbers(item.text, spelled)
        // „bleiben“ oder „sehen“ allein ist keine Aufgabe.
        guard !words.isEmpty, item.kind != .task || item.text.split(separator: " ").count > 1 else { return nil }
        // „machen wir auf, am 19. März“ ist eine Verabredung, keine Aufgabe für jemanden.
        let isShared = TextCleanup.fold(item.text).split { !$0.isLetter }.contains { ["wir", "we", "nous", "noi", "nosotros"].contains($0) }
        guard item.kind != .task || !isShared else { return nil }
        // Eine Kernaussage muss enger belegt sein: Sonst verknüpft das Modell gern zwei Sätze zu einer Begründung, die niemand genannt hat.
        let strict = item.kind == .keyPoint
        let near = max(0, item.line - (strict ? 3 : MeetingSummarizer.before))..<min(lines.count, item.line + (strict ? 2 : MeetingSummarizer.after) + 1)
        let said = near.reduce(into: Set<String>()) { $0.formUnion(stems[$1]) }
        let counted = near.reduce(into: Set<String>()) { $0.formUnion(numbers[$1]) }
        // Stehen alle Zahlen in dem einen Beitrag, ist die Stelle sicher, und die Worte dazu dürfen freier sein.
        let isExact = figures.contains { $0.count > 1 } && figures.isSubset(of: numbers[item.line])
        // Ein Wort darf immer fehlen: Aus „ich rufe an“ macht das Modell „anrufen“.
        let tolerated = max(words.count > 1 ? 1 : 0, Int((isExact ? 0.5 : strict ? 0.25 : 0.4) * Double(words.count)))
        guard figures.isSubset(of: counted), words.subtracting(said).count <= tolerated else { return nil }

        var item = item
        // Seltene Wörter und Zahlen zeigen, wo es wirklich steht. Bei Gleichstand gilt die genannte Stelle.
        func overlap(_ i: Int) -> Double {
            words.intersection(stems[i]).union(figures.intersection(numbers[i])).reduce(0) { $0 + rarity[$1, default: 0] + 0.1 }
        }
        // Wer etwas zusagt, sagt es genau dort, auch wenn die Sache vorher ausführlicher zur Sprache kam.
        if !item.isPromise, let best = near.max(by: { overlap($0) < overlap($1) }), overlap(best) > overlap(item.line) + 0.5 { item.line = best }
        guard objection(to: item, near) == nil else { return nil }
        item.text = withoutGuesses(item.text, at: item.line)
        if let due = item.due, !isDate(due) || !Self.numbers(due, spelled).isSubset(of: counted) || !Self.stems(due).isEmpty && Self.stems(due).isDisjoint(with: said) { item.due = nil }
        return item
    }

    /// Was gegen einen Punkt spricht, obwohl die Wörter vorkommen.
    private func objection(to item: MeetingSummarizer.Candidate, _ near: Range<Int>) -> String? {
        let reason = !hasSameNegation(item) ? "Verneinung" : namesSomebodyNew(item.text, near) ? "Name" : hasOtherUnit(item.text, near) ? "Einheit"
            : isOpposite(item) ? "Richtung" : nil
        if let reason { log("  \(reason) passt nicht: \(item.text)") }
        return reason
    }

    /// „Die Miete wird nicht erhöht“ und „wird erhöht“ unterscheidet kein Wortvergleich: Verneint muss beides sein oder keins.
    private func hasSameNegation(_ item: MeetingSummarizer.Candidate) -> Bool {
        func isNegated(_ text: some StringProtocol) -> Bool {
            let words = TextCleanup.fold(String(text)).split { !$0.isLetter && $0 != "'" && $0 != "’" }.map { $0.replacingOccurrences(of: "’", with: "'") }
            return words.contains(where: negations.contains)
        }
        let words = Self.stems(item.text).subtracting(negations.map { String($0.prefix(5)) }).union(Self.numbers(item.text, spelled))
        // Verneint das Modell, muss in dem Beitrag oder dem davor eine Verneinung stehen.
        func common(_ part: Substring) -> Int { words.intersection(Self.stems(String(part)).union(Self.numbers(String(part), spelled))).count }
        let said = lines[item.line].text.replacing(#/(\d)\./#) { $0.output.1 }  // „am 13. gemacht“ endet dort nicht
        if isNegated(item.text) {
            // „Die Miete wird erhöht, aber der Strom nicht“ verneint nur den Strom.
            let clauses = said.split { ".!?;,".contains($0) }
            if let source = clauses.indices.max(by: { common(clauses[$0]) < common(clauses[$1]) }), common(clauses[source]) > 0, !isNegated(clauses[source]), source + 1 < clauses.count {
                let next = clauses[source + 1], first = TextCleanup.fold(String(next)).split { !$0.isLetter }.first.map(String.init) ?? ""
                if ["aber", "doch", "jedoch", "but", "mais", "ma", "pero"].contains(first), isNegated(next), common(next) == 0 { return false }
            }
            return isNegated(lines[item.line].text) || item.line > 0 && isNegated(lines[item.line - 1].text)
        }
        // Verneint es nicht, darf der Teilsatz nicht verneint sein, auf den es sich stützt. „Nicht am 13., sondern am 20.“ sagt beides.
        for sentence in said.split(whereSeparator: { ".!?;".contains($0) }) where isNegated(sentence) {
            let words = Set(TextCleanup.fold(String(sentence)).split { !$0.isLetter }.map(String.init))
            guard words.isDisjoint(with: ["sondern", "but", "mais", "bensi", "ma", "sino", "stattdessen", "instead"]) else { continue }
            let clauses = said.split { ".!?;,".contains($0) }
            if let source = clauses.max(by: { common($0) < common($1) }), common(source) > 1, isNegated(source) { return false }
        }
        return true
    }

    private static let rising = ["gestiegen", "steig", "stieg", "gewachsen", "erhoht", "increas", "rose", "risen", "grew", "grown", "augment", "aument", "salit", "cresciut", "subid", "crecid"]
    private static let falling = ["gefallen", "gesunken", "sink", "sank", "gesenkt", "decreas", "fell", "fallen", "dropped", "baiss", "diminu", "dimin", "sces", "calat", "bajad", "caid", "dismin"]

    /// „um 6 Prozent gefallen“ ist kein Beleg für „gestiegen“.
    private func isOpposite(_ item: MeetingSummarizer.Candidate) -> Bool {
        func directions(_ text: String) -> (up: Bool, down: Bool) {
            let words = TextCleanup.fold(text).split { !$0.isLetter }
            return (words.contains { word in Self.rising.contains { word.hasPrefix($0) } }, words.contains { word in Self.falling.contains { word.hasPrefix($0) } })
        }
        let claimed = directions(item.text), said = directions(lines[item.line].text)
        return claimed.up && !claimed.down && said.down && !said.up || claimed.down && !claimed.up && said.up && !said.down
    }

    /// Nennt der Punkt einen Menschen, eine Firma oder einen Ort, von dem hier niemand gesprochen hat?
    private func namesSomebodyNew(_ text: String, _ near: Range<Int>) -> Bool {
        let said = Set(near.flatMap { TextCleanup.fold(lines[$0].text).split { !$0.isLetter }.map(String.init) })
        return TextCleanup.queue.sync {  // wie beim Säubern: nie zwei Namenserkennungen zugleich
            let tagger = NLTagger(tagSchemes: [.nameType])
            tagger.string = text
            var isNew = false
            tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType, options: [.omitWhitespace, .omitPunctuation]) { tag, range in
                guard let tag, [.personalName, .placeName, .organizationName].contains(tag) else { return true }
                let name = TextCleanup.fold(String(text[range]))
                // „Meyers Angebot“ und „Meyer“ sind derselbe.
                if name.count >= 3, !said.contains(where: { $0 == name || $0 + "s" == name || name + "s" == $0 }) { isNew = true }
                return !isNew
            }
            return isNew
        }
    }

    private static let units: [String: String] = [
        "%": "%", "prozent": "%", "percent": "%", "pourcent": "%", "€": "eur", "euro": "eur", "euros": "eur", "dollar": "usd", "dollars": "usd", "$": "usd", "franken": "chf",
        "millionen": "mio", "million": "mio", "millions": "mio", "milioni": "mio", "milione": "mio", "millones": "mio", "millon": "mio",
        "milliarden": "mrd", "milliarde": "mrd", "billion": "mrd", "milliards": "mrd", "milliard": "mrd", "miliardi": "mrd", "miliardo": "mrd",
        "stunden": "h", "stunde": "h", "hours": "h", "hour": "h", "heures": "h", "ore": "h", "horas": "h", "minuten": "min", "minutes": "min", "minuti": "min", "minutos": "min",
        "tage": "d", "tagen": "d", "days": "d", "jours": "d", "giorni": "d", "dias": "d", "wochen": "w", "weeks": "w", "semaines": "w", "settimane": "w", "semanas": "w",
        "monate": "m", "monaten": "m", "months": "m", "mois": "m", "mesi": "m", "meses": "m", "jahre": "y", "jahren": "y", "years": "y", "ans": "y", "anni": "y", "anos": "y",
    ]

    /// „2 Millionen“ und „2 Milliarden“, „6 Prozent“ und „6 Euro“: dieselbe Zahl, etwas anderes.
    private func hasOtherUnit(_ text: String, _ near: Range<Int>) -> Bool {
        let wanted = Self.quantities(text, spelled)
        guard !wanted.isEmpty else { return false }
        let said = near.flatMap { Self.quantities(lines[$0].text, spelled) }
        return wanted.contains { quantity in
            let same = said.filter { $0.number == quantity.number }
            return !same.isEmpty && !same.contains { $0.unit == quantity.unit }
        }
    }

    /// Zahlen mit einer bekannten Einheit gleich dahinter.
    private static func quantities(_ text: String, _ spelled: [String: String]) -> [(number: String, unit: String)] {
        let words = TextCleanup.fold(text).replacingOccurrences(of: "%", with: " % ").replacingOccurrences(of: "€", with: " € ")
            .split(whereSeparator: \.isWhitespace).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?()\"„“”")) }
        return words.indices.dropLast().compactMap { i in
            guard let number = numbers(words[i], spelled).first ?? spelled[words[i]], let unit = units[words[i + 1]] else { return nil }
            return (number, unit)
        }
    }

    /// Begründungen reimt sich das Modell gern zusammen: „…, da das Portal nicht geplant ist“. Ein solcher Nebensatz am Ende bleibt nur,
    /// wenn er ganz in dem einen Beitrag steckt.
    private func withoutGuesses(_ text: String, at line: Int) -> String {
        for reason in prompt.reasons {
            guard let start = text.range(of: ", \(reason) ", options: .caseInsensitive) else { continue }
            let clause = text[start.upperBound...]
            let said = Set(TextCleanup.fold(lines[line].text).split { !$0.isLetter && $0 != "'" })
            let isSaid = TextCleanup.fold(reason).split(separator: " ").allSatisfy(said.contains) && Self.stems(String(clause)).isSubset(of: stems[line])
            if !isSaid { return text[..<start.lowerBound] + "." }
        }
        return text
    }

    /// „bis Freitag“, „diese Woche“, „am 12.“ – aber nicht „für 18.500 Euro“.
    private func isDate(_ due: String) -> Bool {
        let words = TextCleanup.fold(due).split { !$0.isLetter && $0 != "'" }.map(String.init)
        // „Jeden Abend“ ist eine Gewohnheit, keine Frist.
        guard !words.contains(where: { ["jede", "jeden", "jedes", "every", "chaque", "ogni", "cada"].contains($0) }) else { return false }
        return words.contains { PolishWords.weekdaysAndMonths.contains($0) || prompt.times.contains($0) } || due.contains(#/\d\d?(?:\.|st|nd|rd|th|er)(?:\s|$)|\d:\d\d/#)
    }

    /// Nennt der Satz eine Frist? „Der Entwurf wird bis zum 16. Februar gebaut“ ist eine Aufgabe, keine Entscheidung.
    func hasDeadline(_ text: String) -> Bool {
        let words = TextCleanup.fold(text).split(whereSeparator: \.isWhitespace).map(String.init)
        return words.indices.contains { i in
            // „von fünf bis dreizehn Uhr“ ist keine Frist.
            prompt.deadlines.contains(words[i]) && !words[max(0, i - 4)..<i].contains { ["von", "vom", "from", "between"].contains($0) } && isDate(words[(i + 1)...].prefix(4).joined(separator: " "))
        }
    }

    /// Wer eine Aufgabe übernimmt, kann das Modell nicht sicher sagen. Ein Name gilt nur, wenn er in demselben Beitrag fällt und dort
    /// kein anderer aus der Runde genannt ist, der es auch sein könnte.
    func isOwner(_ owner: String, of item: MeetingSummarizer.Candidate, among people: Set<String>) -> Bool {
        let said = Set(TextCleanup.fold(lines[item.line].text).split { !$0.isLetter }.map(String.init))
        func isNamed(_ person: String) -> Bool {
            let names = TextCleanup.fold(person).split { !$0.isLetter }.map(String.init)
            return !names.isEmpty && names.contains(where: said.contains)
        }
        let everyone: Set<String> = ["wir", "alle", "team", "we", "all", "everyone", "everybody", "us", "nous", "tous", "equipe", "noi", "tutti", "nosotros", "todos", "equipo"]
        return !everyone.contains(TextCleanup.fold(owner)) && isNamed(owner) && !people.contains { $0 != owner && isNamed($0) }
    }

    /// Wie viel eine Aussage an Zahlen trägt: „61 Tonnen“ sagt mehr als „zwei Autos“.
    func figures(in text: String) -> Double { Self.numbers(text, spelled).reduce(0) { $0 + ($1.count > 1 ? 1 : 0.5) } }

    /// Fällt hier ein Wort, mit dem jemand etwas zurücknimmt? Sonst lohnt die Frage danach nicht.
    func mayCorrect(_ line: Int) -> Bool {
        let text = TextCleanup.fold(lines[line].text)
        return prompt.reversals.contains { text.contains($0) }
    }

    /// „68 Tonnen“ – und wenig später „richtig sind 61 Tonnen“: Dann stimmt die erste Zahl nicht, auch wenn das Modell die Berichtigung übersieht.
    func isCorrectedLater(_ item: MeetingSummarizer.Candidate) -> Bool {
        let measures = Self.measures(item.text, spelled)
        guard !measures.isEmpty else { return false }
        return lines.indices.dropFirst(item.line + 1).prefix(12).contains { i in
            let text = TextCleanup.fold(lines[i].text)
            guard prompt.fixes.contains(where: text.contains), !["nicht nur", "not only"].contains(where: text.contains) else { return false }
            let later = Self.measures(lines[i].text, spelled)
            // Euro und Prozent kommen überall vor: Dann muss es auch um dieselbe Sache gehen.
            let topic = Self.stems(item.text).intersection(stems[i].union(stems[i - 1])).subtracting(measures.map(\.unit))
            return measures.contains { measure in
                (!topic.isEmpty || !Self.units.keys.contains { $0.hasPrefix(measure.unit) }) && later.contains { $0.unit == measure.unit && $0.number != measure.number } && !numbers[item.line].isSuperset(of: later.filter { $0.unit == measure.unit }.map(\.number))
            }
        }
    }

    /// Wo wird später noch einmal davon gesprochen? Mindestens vier Beiträge weiter: Was gleich danach kommt, stand schon im selben Abschnitt.
    func laterMention(of item: MeetingSummarizer.Candidate) -> Int? {
        let text = item.text + " " + (item.due ?? "")
        let words = Self.stems(text).union(Self.numbers(text, spelled)), first = item.line + 4
        func weight(_ words: Set<String>) -> Double { words.reduce(0) { $0 + rarity[$1, default: 0] } }
        guard first < lines.count - 1 else { return nil }
        let best = (first..<lines.count - 1).map { i in
            (line: i, weight: weight((max(first, i - 1)...i + 1).reduce(into: Set<String>()) { $0.formUnion(words.intersection(stems[$1].union(numbers[$1]))) }))
        }.max { ($0.weight, -$0.line) < ($1.weight, -$1.line) }
        guard let best, best.weight >= max(3.5, 0.25 * weight(words)) else { return nil }
        return best.line
    }

    /// Hebt das Spätere das Frühere auf? Es handelt von derselben Sache und nennt andere Zahlen oder verneint gerade die alte.
    func replaces(_ new: MeetingSummarizer.Candidate, _ old: MeetingSummarizer.Candidate) -> Bool {
        let before = old.text + " " + (old.due ?? "")
        // Dass beides im März ist, macht es nicht zur selben Sache.
        let dates = Set(PolishWords.weekdaysAndMonths.union(prompt.times).map { String($0.prefix(5)) })
        let a = Self.stems(before).subtracting(dates), b = Self.stems(new.text).subtracting(dates), common = a.intersection(b)
        // „Samstags offen ab März“, dann „stattdessen donnerstags bis acht“: Geht es beide Male um einen Termin, genügt ein gemeinsames Wort.
        func isDated(_ text: String) -> Bool { isDate(text.trimmingCharacters(in: .punctuationCharacters)) }
        let isMoved = mayCorrect(new.line) && isDated(before) && isDated(new.text)
        // „Budget für Berlin“ und „Budget für Hamburg“, der Testlauf und die Liste dafür: zwei verschiedene Dinge.
        guard !Self.areApart(Self.marks(before).subtracting(dates), Self.marks(new.text).subtracting(dates)) else { return false }
        // Der Umsatz im April berichtigt nicht den im März.
        let months = Self.stems(before).intersection(dates), later = Self.stems(new.text).intersection(dates)
        guard old.kind != .keyPoint || !Self.areApart(months, later) else { return false }
        // „Das Sommerfest ist am 4. Juli“, „Das Sommerfest ist am 18. Juli“: Bis auf den Tag steht dasselbe da.
        let isSameButDate = a == b && isDated(before) && isDated(new.text)
        guard new.line > old.line, common.count > (isMoved || isSameButDate ? 0 : 1), isMoved || 2 * common.count >= min(a.count, b.count), common.contains(where: { rarity[$0, default: 0] >= min(2, 0.4 * log2(Double(lines.count))) }) else { return false }
        let was = Self.numbers(before, spelled), now = Self.numbers(new.text, spelled)
        if !was.subtracting(now).isEmpty, !now.subtracting(was).isEmpty { return true }
        // „öffnet am 19. März nicht mehr“, „nicht am 13., sondern am 20.“ – aber nicht „nicht am 3., die Daten kommen erst am 15.“
        let words = TextCleanup.fold(new.text).split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map(String.init)
        guard let no = words.firstIndex(where: negations.contains) else { return false }
        let counted = words.indices.filter { words[$0].contains(where: \.isNumber) }
        guard let nearest = counted.min(by: { abs($0 - no) < abs($1 - no) }) else { return was.isEmpty && common.count == a.count }
        return !Self.numbers(words[nearest], spelled).isDisjoint(with: was)
    }

    /// Fällt die Sache ganz aus? „Die Führung muss abgesagt werden“ – und an der Stelle ist wirklich von der Führung die Rede.
    func cancels(_ later: MeetingSummarizer.Candidate, _ item: MeetingSummarizer.Candidate, _ cancelled: [String]) -> Bool {
        // „… wird nicht abgesagt“, „Die Band vom Sommerfest ist abgesagt“: Ausfallen muss die Sache selbst.
        let clauses = later.text.split { ".!?;,".contains($0) }.map { TextCleanup.fold(String($0)) }.filter { clause in cancelled.contains(where: clause.contains) }
        guard later.line > item.line, clauses.contains(where: { isAbout(item, $0, cancelled) }) else { return false }
        let near = max(0, later.line - 1)..<min(lines.count, later.line + 2)
        let said = near.reduce(into: Set<String>()) { $0.formUnion(stems[$1]) }
        return Self.stems(item.text).intersection(Self.stems(later.text)).intersection(said).contains { rarity[$0, default: 0] >= min(2, 0.4 * log2(Double(lines.count))) }
    }

    /// Ist das, was in diesem Teilsatz ausfällt, die Sache aus dem Punkt?
    private func isAbout(_ item: MeetingSummarizer.Candidate, _ clause: String, _ cancelled: [String]) -> Bool {
        let words = clause.split { !$0.isLetter && $0 != "'" }.map(String.init)
        let asides: Set<String> = ["leider", "damit", "deshalb", "daher", "somit", "jetzt", "unfortunately", "therefore", "malheureusement", "finalement", "purtroppo", "lamentablemente", "finalmente"]
        guard !words.contains(where: negations.contains), let subject = words.first(where: { word in
            word.count >= 4 && !PolishWords.small.contains(word) && !asides.contains(word) && !cancelled.contains(where: word.contains)
        }) else { return false }
        // „Die Eröffnung“ und „öffnet“, „Führungen“ und „Führung“ – aber nicht „Sommerfestband“ und „Sommerfest“.
        return TextCleanup.fold(item.text).split { !$0.isLetter }.contains { word in
            word.count >= 4 && (word.prefix(5) == subject.prefix(5) ? abs(word.count - subject.count) <= 3 : subject.dropFirst().contains(word.prefix(4)))
        }
    }

    /// Zahlen mit dem Wort dahinter: „68 Tonnen“, „1,8 Prozent“.
    private static func measures(_ text: String, _ spelled: [String: String]) -> [(number: String, unit: String)] {
        text.matches(of: #/(\d+(?:[.,]\d+)*|\p{L}+)\.?[\s\u{A0}]+(\p{L}{4,})/#).compactMap { match in
            guard let number = numbers(String(match.1), spelled).first, let unit = stems(String(match.2)).first else { return nil }
            return (number, unit)
        }
    }

    /// Trifft die Berichtigung diesen früheren Punkt? Er nennt die falsche Zahl, oder er handelt fast nur von dem, was nicht mehr gilt.
    func isWithdrawn(_ item: MeetingSummarizer.Candidate, by correction: MeetingSummarizer.Correction) -> Bool {
        guard item.line < correction.line else { return false }
        let old = Self.stems(correction.old), new = Self.stems(correction.new), words = Self.stems(item.text + " " + (item.due ?? ""))
        let wrong = Self.numbers(correction.old, spelled).subtracting(Self.numbers(correction.new, spelled))
        let figures = Self.numbers(item.text + " " + (item.due ?? ""), spelled)
        // Steht das Neue schon drin, ist es nicht das Alte.
        let right = Self.numbers(correction.new, spelled).subtracting(Self.numbers(correction.old, spelled))
        guard right.isEmpty || !right.isSubset(of: figures) else { return false }
        let topic = words.intersection(old.union(new).union(stems[correction.line]))
        // Eine große Zahl ist eindeutig. Bei einer kleinen muss dasselbe gezählt sein („drei Leute“, nicht „drei Wochen“) oder das Thema passen.
        let same = wrong.intersection(figures)
        if !same.isEmpty {
            let before = Self.measures(correction.old, spelled), now = Self.measures(item.text + " " + (item.due ?? ""), spelled)
            // „64 Kinder, zwei Klassen | der ganze Jahrgang“ stellt die 64 nicht richtig: Dafür müsste eine andere Zahl von Kindern folgen.
            let after = Self.measures(correction.new, spelled)
            return same.contains { $0.count > 2 } || before.contains { old in
                same.contains(old.number) && now.contains { $0 == old } && (after.isEmpty && right.isEmpty && correction.new.isEmpty || after.contains { $0.unit == old.unit })
            }
                || Double(topic.count) >= 0.5 * Double(words.count) && topic.count > 1
        }
        // „Trovanda ist gestorben“: Was vorn steht, ist vom Tisch, mit allem, was daran hing.
        let subject = correction.new.isEmpty ? Set(TextCleanup.fold(correction.old).split { !$0.isLetter }.first { $0.count >= 4 }.map { String($0.prefix(5)) }.map { [$0] } ?? []) : old
        if !subject.isEmpty, subject.count <= 2, subject != new, subject.isSubset(of: words), subject.contains(where: { rarity[$0, default: 0] >= 3 }) { return true }
        // Ohne Zahl zählt nur, was dem Neuen wirklich widerspricht: Zweimal dasselbe in anderen Worten nimmt nichts zurück.
        guard wrong.isEmpty, !words.isEmpty, !Self.isSame(correction.new, correction.old) else { return false }
        return Double(topic.count) >= 0.6 * Double(words.count) && !words.isDisjoint(with: old)
    }

    /// Sagen beide dasselbe, auch wenn der eine Punkt ausführlicher ist? Hier zählen Zahlen und Fristen mit.
    func covers(_ point: MeetingSummarizer.Candidate, _ item: MeetingSummarizer.Candidate) -> Bool {
        func parts(_ item: MeetingSummarizer.Candidate) -> Set<String> {
            let text = item.text + " " + (item.due ?? "")
            return Self.stems(text).union(Self.numbers(text, spelled))
        }
        let a = parts(point), b = parts(item), common = a.intersection(b).count
        return Self.isSame(point.text, item.text) || (common >= 3 && Double(common) >= 0.6 * Double(min(a.count, b.count)))
    }

    /// Doppelt genannt? Anders als `covers` und `isSame` zählt hier jeder Unterschied: „Angebot an Meyer“ und „Angebot an Schulz“ sind zwei Aufgaben.
    func isDuplicate(_ a: MeetingSummarizer.Candidate, _ b: MeetingSummarizer.Candidate) -> Bool {
        // Dieselbe Stelle, und der eine sagt nur mehr als der andere: „den Vertrag schicken“, „den Vertrag an Frau Hahn schicken“.
        let first = Self.stems(a.text), second = Self.stems(b.text)
        if a.line == b.line, a.kind == b.kind, !first.isEmpty, !second.isEmpty, first.isSubset(of: second) || second.isSubset(of: first) { return true }
        return covers(a, b) && !Self.differ(a.text + " " + (a.due ?? ""), b.text + " " + (b.due ?? ""), spelled)
    }

    /// „Aylin ruft Frau Lorenz bis Donnerstag an“ ist keine Entscheidung, wenn genau dort jemand zusagt, Frau Lorenz bis dahin anzurufen.
    func isPromised(_ item: MeetingSummarizer.Candidate, by promise: MeetingSummarizer.Candidate) -> Bool {
        let wanted = Self.stems(promise.text)
        return promise.isPromise && promise.due != nil && abs(promise.line - item.line) <= 2 && !wanted.isEmpty && 3 * wanted.intersection(Self.stems(item.text)).count >= 2 * wanted.count
    }

    /// Sagt der zweite Punkt an derselben Stelle dasselbe, nur genauer?
    func isFuller(_ a: MeetingSummarizer.Candidate, than b: MeetingSummarizer.Candidate) -> Bool {
        a.line == b.line && Self.stems(a.text).isStrictSuperset(of: Self.stems(b.text))
    }

    /// Hat jeder der beiden eine Zahl oder ein großgeschriebenes Wort, das der andere nicht hat?
    static func differ(_ a: String, _ b: String, _ spelled: [String: String] = [:]) -> Bool {
        areApart(numbers(a, spelled), numbers(b, spelled)) || areApart(marks(a), marks(b))
    }

    /// Namen und, im Deutschen, Hauptwörter.
    private static func marks(_ text: String) -> Set<String> {
        Set(text.split { !$0.isLetter }.dropFirst().filter { $0.first!.isUppercase && $0.count >= 3 }.map { String(TextCleanup.fold(String($0)).prefix(5)) })
    }

    private static func areApart(_ a: Set<String>, _ b: Set<String>) -> Bool { !a.subtracting(b).isEmpty && !b.subtracting(a).isEmpty }

    /// Zwei Punkte, die dasselbe sagen.
    static func isSame(_ a: String, _ b: String) -> Bool {
        let first = stems(a), second = stems(b)
        guard !first.isEmpty, !second.isEmpty else { return a == b }
        let common = Double(first.intersection(second).count)
        return common >= 0.6 * Double(min(first.count, second.count)) && common >= 0.4 * Double(max(first.count, second.count))
    }

    /// Wörter ab vier Buchstaben, gekürzt: „Fotografin“ und „Fotografen“ gelten als dasselbe.
    static func stems(_ text: String) -> Set<String> {
        Set(TextCleanup.fold(text).split { !$0.isLetter }.filter { $0.count >= 4 }.map { String($0.prefix(5)) })
    }

    /// „1,4“ und „1.4“ gelten gleich, „1.400“ und „1400“ auch, dazu
    /// ausgeschriebene Zahlen: Das Modell macht aus „zwölf“ gern „12“.
    static func numbers(_ text: String, _ spelled: [String: String]) -> Set<String> {
        let digits = text.matches(of: #/\d+(?:[.,:]\d+)*/#).map { match -> String in
            let number = String(match.output)
            return number.wholeMatch(of: #/\d{1,3}(?:[.,]\d{3})+/#) != nil ? number.filter(\.isNumber) : number.replacingOccurrences(of: ",", with: ".")
        }
        return Set(digits + text.lowercased().split { !$0.isLetter && $0 != "-" }.compactMap { spelled[String($0)] })
    }

    /// „eins“ bis „hundert“ in der Sprache des Meetings.
    private static func spelledNumbers(_ language: String) -> [String: String] {
        let formatter = NumberFormatter()
        formatter.numberStyle = .spellOut
        formatter.locale = Locale(identifier: language)
        return Dictionary((2...100).compactMap { number in
            formatter.string(from: number as NSNumber).map { ($0.replacingOccurrences(of: "\u{AD}", with: ""), String(number)) }
        }, uniquingKeysWith: { first, _ in first })
    }
}
