import Foundation

/// Gibt einem Diktat in Mail oder Outlook die Form einer Mail: Leerzeile nach der Anrede und vor dem Gruß, der Name darunter.
/// Feste Regeln statt Sprachmodell – das geht sofort, und kein Wort ändert sich.
struct MailForm {
    /// „Hallo Frau Meyer,“ – leer, wenn keine Anrede zu erkennen ist.
    var greeting = ""
    var body: String
    /// „Viele Grüße“ und darunter der Name.
    var closing = ""

    var text: String { [greeting, body, closing].filter { !$0.isEmpty }.joined(separator: "\n\n") }

    init(_ text: String, language: String, greeting: Bool = true, closing: Bool = true) {
        body = text
        if greeting { splitGreeting(language: language) }
        if closing { splitClosing(language: language) }
    }

    // MARK: Anrede

    /// Nach diesen folgt ein Name oder Titel, sonst ist es keine Anrede („Liebe ist …“).
    private static let titled = ["sehr geehrte", "sehr geehrter", "sehr geehrtes", "liebe", "lieber", "liebes", "dear", "cher", "chere", "chers", "cheres",
                                 "gentile", "gentili", "egregio", "egregi", "spettabile", "caro", "cara", "cari", "care", "estimado", "estimada", "estimados",
                                 "estimadas", "querido", "querida", "queridos", "queridas"]
    private static let open = ["hallo", "hi", "hey", "guten tag", "guten morgen", "guten abend", "moin", "servus", "gruezi", "hello", "good morning",
                               "good afternoon", "good evening", "bonjour", "bonsoir", "salut", "buongiorno", "buonasera", "ciao", "salve", "hola",
                               "buenos dias", "buenas tardes", "coucou", "madame monsieur", "mesdames messieurs"]
    /// Was in einer Anrede klein geschrieben steht.
    private static let small: Set<String> = [
        "zusammen", "und", "liebes", "ihr", "beiden", "all", "everyone", "team", "there", "both", "and", "a", "tous", "toutes", "et", "tutti", "e", "todos",
        "todas", "y", "van", "von", "de", "der", "di", "la",
    ]
    private static let titles: Set<String> = [
        "ingegner", "ingegnere", "dottor", "dottore", "dottoressa", "avvocato", "professor", "professore", "professoressa", "signor", "signora", "signori", "ditta",
        "senor", "senora", "senores", "madame", "monsieur", "maitre", "docteur", "professeur", "collega", "colleghi", "companeros", "collegues",
    ]

    private static let weekdays: Set<String> = [
        "montag", "dienstag", "mittwoch", "donnerstag", "freitag", "samstag", "sonnabend", "sonntag", "heute", "morgen", "monday", "tuesday", "wednesday", "thursday",
        "friday", "saturday", "sunday",
    ]

    private mutating func splitGreeting(language: String) {
        let words = Words(body)
        var end = 0
        // „Liebe Frau Meyer, lieber Herr Schulz,“ sind zwei Anreden hintereinander.
        while let next = Self.salutation(in: words, from: end) { end = next }
        guard end > 0, end < words.cores.count else { return }
        let gap = words.split(end)
        greeting = words.text(0..<end) + gap.before
        // Nach dem Komma geht es im Deutschen klein weiter, im Englischen, Französischen und Spanischen groß.
        let next = words.cores[end]
        let capitalizes = ["en", "fr", "es"].contains(language) && next.allSatisfy { $0.isLowercase || "'’".contains($0) }
        body = gap.after + (capitalizes ? next.prefix(1).uppercased() + next.dropFirst() : next)
            + words.text((end + 1)..<words.cores.count, leading: true) + words.gaps.last!
    }

    /// Das Wort nach der Anrede, die bei `start` beginnt. nil, wenn dort keine steht.
    private static func salutation(in words: Words, from start: Int) -> Int? {
        func opens(_ list: [String]) -> Int? {
            list.map { $0.split(separator: " ").map(String.init) }.sorted { $0.count > $1.count }.first { phrase in
                start + phrase.count <= words.cores.count && phrase.indices.allSatisfy { words.keys[start + $0] == phrase[$0] }
            }?.count
        }
        let title = opens(titled)
        guard let count = title ?? opens(open) else { return nil }
        let name = start + count
        if title != nil {
            guard name < words.cores.count, words.cores[name].first?.isUppercase == true || titles.contains(words.keys[name]),
                  !weekdays.contains(words.keys[name]) else { return nil }  // „Lieber Montag, da habe ich Zeit.“
        }
        for i in name...(name + 6) where i < words.cores.count {
            let marks = Gap(words.gaps[i]).marks
            guard i > start, !marks.isEmpty, !words.keepsPeriod(i - 1) else {
                // In einer Anrede stehen nur Namen, Titel und „zusammen“ – kein Satz.
                if i < name || words.cores[i].first?.isUppercase == true || small.contains(words.keys[i]) || titles.contains(words.keys[i]) { continue }
                return nil
            }
            if marks.contains("?") { return nil }
            // „Buongiorno, ingegner Salvemini,“ – das Komma steht mitten in der Anrede.
            if i == name, marks == ",", let rest = (i + 1...i + 4).first(where: { $0 < words.cores.count && !Gap(words.gaps[$0]).marks.isEmpty }),
               words.cores[(i + 1)..<rest].allSatisfy({ $0.first?.isUppercase == true }), words.cores[i].first?.isUppercase == true { return rest }
            return i
        }
        return nil
    }

    // MARK: Gruß

    private static let closings = [
        "mit freundlichen grussen", "mit freundlichem gruss", "mit besten grussen", "mit herzlichen grussen", "mit lieben grussen", "viele grusse", "viele liebe grusse",
        "liebe grusse", "beste grusse", "herzliche grusse", "schone grusse", "freundliche grusse", "besten gruss", "lieben gruss", "herzlichen gruss",
        "schonen gruss", "grusse", "gruss", "bis dann", "bis bald", "bis morgen", "lg", "vg", "mfg", "bg",
        "best regards", "kind regards", "warm regards", "regards", "best wishes", "all the best", "best", "cheers", "sincerely", "yours sincerely",
        "vielen dank", "besten dank", "danke dir", "danke", "many thanks", "thanks a lot", "thanks", "thank you", "talk soon", "see you", "take care",
        "cordialement", "bien cordialement", "bien a vous", "meilleures salutations", "amicalement", "a bientot", "bises", "bisous", "grosses bises", "je t'embrasse", "bien a toi", "salutations distinguees",
        "cordiali saluti", "distinti saluti", "un caro saluto", "un saluto", "saluti", "a presto", "un abbraccio", "un bacio", "baci",
        "atentamente", "saludos cordiales", "un cordial saludo", "un saludo", "saludos", "un abrazo", "abrazos", "un beso", "besos", "hasta pronto", "hasta luego",
    ].map { $0.split(separator: " ").map(String.init) }.sorted { $0.count > $1.count }

    private mutating func splitClosing(language: String) {
        let words = Words(body)
        let count = words.cores.count
        // Der Gruß ist der letzte Satz: „Danke und liebe Grüße, Reto“. Fehlt der Punkt davor, muss er groß anfangen.
        let sentence = (1..<max(1, count)).last { words.startsSentence($0) }
        for closing in Self.closings {
            for phrase in max(1, count - closing.count - 4)..<max(1, count) where phrase + closing.count <= count {
                guard closing.indices.allSatisfy({ words.keys[phrase + $0] == closing[$0] }) else { continue }
                var start = phrase
                if let sentence, phrase - sentence <= 3, sentence <= phrase {
                    start = sentence
                } else if closing.count == 1 || words.cores[phrase].first?.isUppercase != true || !Gap(words.gaps[phrase]).marks.isEmpty { continue }
                let name = phrase + closing.count
                // Danach steht nur noch der Name: „Viele Grüße an deine Frau“ ist kein Schluss.
                let isName = (name..<count).allSatisfy { i in
                    // „Anna von Berg“
                    let isLink = i > name && i + 1 < count && ["von", "van", "der", "den", "de", "del", "della", "di", "da", "la"].contains(words.keys[i])
                    return (isLink || words.cores[i].first?.isUppercase == true) && !words.hasDigit(i)
                }
                guard isName,
                      !Gap(words.gaps[count]).marks.contains("?") else { continue }
                var line = words.text(start..<name)
                if name < count {
                    if language != "de", Gap(words.gaps[name]).marks == "," { line += "," }
                    line += "\n" + words.text(name..<count) + (Gap(words.gaps[count]).marks.contains("!") ? "!" : "")
                } else {
                    line += words.gaps[count].trimmingCharacters(in: .whitespacesAndNewlines)
                }
                let gap = words.split(start)
                self.closing = gap.after + line
                body = words.text(0..<start, leading: true) + gap.before
                return
            }
        }
    }
}

private extension Words {
    /// Der Zwischenraum vor einem Wort, am Leerraum geteilt: „, ¿“ gehört halb zum Wort davor, halb zu dem danach.
    func split(_ i: Int) -> (before: String, after: String) {
        let gap = gaps[i]
        // Im Französischen steht auch vor „?“ und „»“ ein Leerzeichen, nach „«“ ebenso.
        guard let space = gap.indices.last(where: { (i: String.Index) in gap[i].isWhitespace && !gap[..<i].hasSuffix("«") }) else { return (gap, "") }
        return (String(gap[..<space]).replacing(#/\s+$/#, with: ""), String(gap[space...]).replacing(#/^\s+/#, with: ""))
    }

    /// Die Wörter mit dem, was zwischen ihnen steht.
    func text(_ range: Range<Int>, leading: Bool = false) -> String {
        range.reduce(into: "") { $0 += ($1 == range.lowerBound && !leading ? "" : gaps[$1]) + cores[$1] }
    }
}
