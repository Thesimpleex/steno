import Foundation
import NaturalLanguage

/// Gesprochene Befehle ausführen, statt sie zu schreiben: „neuer Absatz“, „neue Zeile“, „neuer Punkt“, „streich das“,
/// „streich den letzten Satz“. Feste Regeln, kein Sprachmodell.
///
/// Ein Befehl gilt nur, wenn er für sich steht. Wer davor und danach kurz Luft holt, bekommt von Whisper dort Satzzeichen:
/// „Hallo Peter, neue Zeile, danke …“. Mitten im Satz („Wir brauchen eine neue Zeile in der Tabelle“) fehlen sie, dann
/// bleibt alles stehen. Im Zweifel gilt es als Text, denn ein überlesener Befehl ist schnell nachgeholt.
enum DictationCommands {
    enum Kind { case paragraph, line, bullet, nextBullet, deleteSentence, deleteThat }

    /// Ändert nichts, wenn kein Befehl vorkommt. „Streich das“ ganz am Anfang bleibt stehen: Gemeint ist das vorige Diktat,
    /// darum kümmert sich `retraction`.
    static func apply(_ text: String, language: String = "auto") -> String {
        let commands = find(in: text, language: language)
        guard !commands.isEmpty else { return text }
        var page = Page(language: language)
        var position = text.startIndex
        for command in commands {
            page.write(text[position..<command.start])
            page.run(command.kind, spoken: text[command.start..<command.end])
            position = command.end
        }
        page.write(text[position...])
        return page.finished
    }

    /// Wird in diesem Text etwas gestrichen? Dann behält der Verlauf, was gesagt wurde.
    static func strikes(_ text: String, language: String = "auto") -> Bool {
        find(in: text, language: language).contains { $0.kind.deletes && $0.start > text.startIndex }
    }

    /// Ob diese Wörter ein Befehl sind. Zweimal „streich den letzten Satz“ ist Absicht und keine Schleife von Whisper.
    static func isCommand(_ spoken: String) -> Bool { wordings.contains(words(in: spoken).map(\.key)) }

    private static let wordings = Set(phrases.values.joined().flatMap(\.wording).map { words(in: $0).map(\.key) })

    // MARK: Das vorige Diktat zurücknehmen

    /// „Streich das“ am Anfang einer Aufnahme.
    struct Retraction: Equatable {
        /// Das ganze vorige Diktat statt nur seines letzten Satzes.
        var everything = false
        var sentences = 0
        /// Was danach noch gesagt wurde.
        var rest = ""
        /// Nach einem Komma: „Streich das, wir treffen uns um vier.“ berichtigt, „Streich das, der Kunde will es nicht.“ nicht.
        var needsCorrection = false

        /// Was davon für das vorige Diktat gilt; nil: Es war ein normaler Satz. Wer nur dessen letzten Satz berichtigt, behält
        /// den Rest.
        func matching(_ previous: String?) -> Retraction? {
            guard needsCorrection else { return self }
            let new = DictationCommands.sentences(in: rest).first ?? []
            let old = DictationCommands.sentences(in: previous ?? "")
            if let last = old.last, DictationCommands.corrects(new, last) {
                var result = self
                result.everything = false
                result.sentences = max(1, sentences)
                return result
            }
            return old.first.map { DictationCommands.corrects(new, $0) } == true ? self : nil
        }

        /// Was vom vorigen Diktat stehen bleibt – immer ein Anfang davon.
        func kept(of text: String, language: String = "auto") -> String {
            everything ? "" : (0..<sentences).reduce(text) { kept, _ in DictationCommands.withoutLastSentence(kept, language: language) }
        }
    }

    static func retraction(in text: String, language: String = "auto") -> Retraction? {
        var result = Retraction()
        var position = text.startIndex
        for command in find(in: text, language: language) where command.start == position {
            guard command.kind.deletes else { break }
            if command.kind == .deleteThat { result.everything = true } else { result.sentences += 1 }
            position = command.end
            result.needsCorrection = edge(text[command.wordsEnd..<command.end], before: false) == .comma
        }
        guard position > text.startIndex else { return nil }
        result.rest = result.needsCorrection ? capitalized(String(text[position...])) : String(text[position...])
        return result
    }

    private static func sentences(in text: String) -> [[String]] {
        text.split { ".!?…\n".contains($0) }.map { words(in: String($0)).map(\.key) }.filter { !$0.isEmpty }
    }

    /// Wer sich berichtigt, sagt denselben Satz noch einmal anders: „Wir treffen uns um drei, streich das, wir treffen uns um vier.“
    /// Die meisten Wörter kommen wieder vor, und er beginnt gleich oder wiederholt mindestens zwei wichtige. Sonst redet er über etwas
    /// Neues: „Folie 4 ist zu voll, streich das. Folie 5 passt.“
    private static func corrects(_ new: some Collection<String>, _ old: some Collection<String>) -> Bool {
        guard let first = new.first, old.count >= 3 else { return false }
        let same = Set(new).intersection(old)
        guard same.count * 3 >= Set(new).count * 2 else { return false }
        let shared = same.filter { $0.count >= 5 || $0.contains(where: \.isNumber) }.count
        if shared >= 2 { return true }
        guard first == old.first else { return false }
        let second = new.dropFirst().first, isSecondShared = second == old.dropFirst().first
        // „Das ist mir zu teuer, streich das, das ist Unsinn.“ beginnt auch gleich, „Das Meeting ist …“ meint dasselbe.
        if pointers.contains(first) { return shared == 1 && isSecondShared && (second?.count ?? 0) >= 5 }
        return shared == 1 || isSecondShared
    }

    private static let pointers: Set = ["das", "dies", "es", "die", "der", "that", "this", "it", "ce", "c'est", "ca", "cela", "questo", "quello",
                                        "eso", "esto", "lo"]

    // MARK: An den Cursor setzen

    /// `before`: das Zeichen vor dem Cursor, nil wenn unbekannt. Vor einen Umbruch gehört kein Leerzeichen, und am Anfang einer
    /// Zeile braucht eine Aufzählung keinen eigenen Umbruch mehr.
    static func place(_ text: String, after before: String?, spaced: Bool) -> String {
        if text.hasPrefix("\n") {
            let atLineStart = before.map { $0.isEmpty || $0.last?.isNewline == true } ?? false
            return atLineStart && text.hasPrefix("\n" + bullet) ? String(text.dropFirst()) : text
        }
        return spaced ? " " + text : text
    }

    static let bullet = "- "

    // MARK: Wortlaut

    /// Der erste Wortlaut jeder Zeile steht in der Übersicht in den Einstellungen.
    static let phrases: [String: [(kind: Kind, wording: [String])]] = [
        "de": [
            (.paragraph, ["neuer Absatz", "neue Absatz", "neuen Absatz"]),  // die beiden letzten: Schweizerdeutsch
            (.line, ["neue Zeile", "neui Zile", "neui Zeile"]),
            (.bullet, ["neuer Punkt", "neuer Stichpunkt", "Stichpunkt", "neuer Aufzählungspunkt", "Aufzählungspunkt", "neue Punkt"]),
            (.nextBullet, ["nächster Punkt", "nächster Stichpunkt", "nächste Punkt", "nächschte Punkt"]),
            // „streicht“, „strich“, „löscht“, „reicht“: So versteht Whisper den Befehl mitten im Redefluss.
            (.deleteThat, ["streich das", "streiche das", "streicht das", "strich das"]),
            (.deleteSentence, ["streich den letzten Satz", "streiche den letzten Satz", "streicht den letzten Satz", "reicht den letzten Satz",
                               "lösch den letzten Satz", "lösche den letzten Satz", "löscht den letzten Satz",
                               "streich de letscht Satz", "streich de letschti Satz", "streich de letzte Satz", "streich dä letscht Satz",
                               "strich de letscht Satz", "lösch de letscht Satz", "lösche de letscht Satz", "lösch de letschti Satz",
                               "lösch de letzte Satz"]),
        ],
        "en": [
            (.paragraph, ["new paragraph"]),
            (.line, ["new line", "newline"]),
            (.bullet, ["bullet point", "new bullet point", "new bullet"]),
            (.nextBullet, ["next bullet point", "next bullet", "next point"]),
            (.deleteThat, ["scratch that", "strike that"]),
            (.deleteSentence, ["delete the last sentence", "delete last sentence", "scratch the last sentence",
                               "strike the last sentence", "remove the last sentence"]),
        ],
        "fr": [
            // Die Mehrzahl klingt gleich, und Whisper schreibt mal das eine, mal das andere.
            (.paragraph, ["nouveau paragraphe", "nouveaux paragraphes"]),
            (.line, ["nouvelle ligne", "à la ligne", "retour à la ligne", "nouvelles lignes"]),
            (.bullet, ["nouveau point", "nouvelle puce", "nouveaux points", "nouvelles puces"]),
            (.nextBullet, ["point suivant", "puce suivante", "points suivants", "puces suivantes"]),
            (.deleteThat, ["efface ça", "effacez ça", "supprime ça", "supprimez ça"]),
            (.deleteSentence, ["supprime la dernière phrase", "supprimez la dernière phrase", "efface la dernière phrase",
                               "effacez la dernière phrase"]),
        ],
        "it": [
            (.paragraph, ["nuovo paragrafo"]),
            (.line, ["nuova riga", "a capo", "nuova linea", "punto e a capo"]),
            (.bullet, ["nuovo punto", "punto elenco", "nuovo punto elenco"]),
            (.nextBullet, ["prossimo punto"]),
            (.deleteThat, ["cancella questo", "cancella quello"]),
            (.deleteSentence, ["cancella l'ultima frase", "elimina l'ultima frase"]),
        ],
        "es": [
            (.paragraph, ["nuevo párrafo", "punto y aparte"]),
            (.line, ["nueva línea"]),
            (.bullet, ["nuevo punto"]),
            (.nextBullet, ["siguiente punto"]),
            (.deleteThat, ["borra eso", "borra esto", "elimina eso"]),
            (.deleteSentence, ["borra la última frase", "elimina la última frase", "borra la última oración"]),
        ],
    ]

    /// Ohne Pause hört Whisper das gesprochene „Punkt“ als Satzzeichen: „neuer.milch, neuer.eier“.
    private static let gluedBullets: [String: String] = ["de": "neuer", "it": "nuovo", "es": "nuevo"]

    private struct Phrase {
        let words: [String]
        let kind: Kind
        var glued = false
    }

    /// Nach dem ersten Wort sortiert, die längsten zuerst. Bei „automatisch“ gelten alle Sprachen.
    private static let index: [String: [String: [Phrase]]] = {
        func table(_ codes: [String]) -> [String: [Phrase]] {
            var all: [Phrase] = []
            for code in codes {
                for (kind, wording) in phrases[code] ?? [] { all += wording.map { Phrase(words: words(in: $0).map(\.key), kind: kind) } }
                if let glued = gluedBullets[code] { all.append(Phrase(words: [glued], kind: .bullet, glued: true)) }
            }
            return Dictionary(grouping: all) { $0.words[0] }.mapValues { $0.sorted { $0.words.count > $1.words.count } }
        }
        let codes = Array(phrases.keys)
        return Dictionary(uniqueKeysWithValues: codes.map { ($0, table([$0])) } + [("auto", table(codes.sorted()))])
    }()

    // MARK: Erkennen

    private struct Word {
        let range: Range<String.Index>
        let key: String
    }

    private static let wordPattern = try! NSRegularExpression(pattern: #"[\p{L}\p{N}]+(?:['’]\p{L}+)?"#)

    private static func words(in text: String) -> [Word] {
        wordPattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            Range(match.range, in: text).map {
                Word(range: $0, key: TextCleanup.fold(String(text[$0])).replacingOccurrences(of: "’", with: "'"))
            }
        }
    }

    fileprivate struct Command {
        var kind: Kind
        var start: String.Index
        var wordsEnd: String.Index
        /// Hinter dem Satzzeichen und den Leerzeichen, die zum Befehl gehören.
        var end: String.Index
    }

    private struct Candidate {
        let phrase: Phrase
        let words: Range<Int>
        let left: Edge
        let right: Edge
    }

    /// Was zwischen zwei Wörtern steht.
    private enum Edge {
        case none      // nichts als ein Leerzeichen, oder ein Anführungszeichen
        case comma     // Komma, Semikolon, Gedankenstrich
        case colon
        case question
        case end       // Satzende, Umbruch, Anfang oder Ende des Textes

        var separates: Bool { self != .none }
        var isolates: Bool { self == .end || self == .comma }
    }

    private static func edge(_ gap: Substring, before: Bool) -> Edge {
        if gap.contains(where: \.isNewline) { return .end }
        var marks = gap.filter { !$0.isWhitespace && $0 != "¡" }
        if before, marks.count > 1, marks.last == ")" { marks.removeLast() }  // „(Das war’s.) Neue Zeile.“
        guard let mark = before ? marks.last : marks.first else { return .none }
        switch mark {
        case ".", "!", "…": return .end
        case "?": return before ? .end : .question
        case ",", ";", "–", "—": return .comma
        case "-": return gap.contains(where: \.isWhitespace) ? .comma : .none
        case ":": return .colon
        default: return .none
        }
    }

    private static func find(in text: String, language: String) -> [Command] {
        guard let index = index[language] ?? index["auto"] else { return [] }
        let words = words(in: text)
        guard words.contains(where: { index[$0.key] != nil }) else { return [] }

        /// Das Satzzeichen vor dem Wort `i`; hinter dem letzten Wort steht das Ende des Textes.
        func edge(at i: Int, before: Bool) -> Edge {
            let start = i == 0 ? text.startIndex : words[i - 1].range.upperBound
            let end = i == words.count ? text.endIndex : words[i].range.lowerBound
            let gap = text[start..<end]
            let found = Self.edge(gap, before: before)
            // Am Rand des Textes trennt der Rand selbst – außer dort steht ein Anführungszeichen oder Fragezeichen.
            if found == .none, i == 0 || i == words.count, gap.allSatisfy(\.isWhitespace) { return .end }
            return found
        }

        var candidates: [Candidate] = []
        var i = 0
        while i < words.count {
            let match = index[words[i].key]?.first { phrase in
                let end = i + phrase.words.count
                guard end <= words.count, zip(words[i..<end], phrase.words).allSatisfy({ $0.key == $1 }) else { return false }
                if phrase.glued {
                    guard end < words.count else { return false }
                    return text[words[i].range.upperBound..<words[end].range.lowerBound] == "." && text[words[end].range].first?.isLetter == true
                        && !domains.contains(words[end].key)
                        && !text[words[end].range.upperBound...].prefix(while: { !$0.isWhitespace }).contains("@")
                }
                return (i + 1..<end).allSatisfy { text[words[$0 - 1].range.upperBound..<words[$0].range.lowerBound].allSatisfy { $0.isWhitespace || $0 == "-" } }
            }
            guard let match else { i += 1; continue }
            let end = i + match.words.count
            var left = edge(at: i, before: true)
            // „… oder z. B. neue Zeile“: Der Punkt gehört zur Abkürzung.
            if left == .end, i > 0, text[words[i].range].first?.isLowercase == true,
               text[words[i - 1].range.upperBound..<words[i].range.lowerBound].first == ".", isAbbreviation(words[i - 1].key) { left = .none }
            candidates.append(Candidate(phrase: match, words: i..<end, left: left, right: edge(at: end, before: false)))
            i = end
        }
        guard !candidates.isEmpty else { return [] }

        let judge = Judge(keys: words.map(\.key), edges: (0...words.count).map { edge(at: $0, before: true) }, candidates: candidates)
        return judge.accepted.map { candidate in
            let last = words[candidate.words.upperBound - 1].range.upperBound
            let next = candidate.words.upperBound == words.count ? text.endIndex : words[candidate.words.upperBound].range.lowerBound
            // Zum Befehl gehören die Satzzeichen danach, nicht aber ein Anführungszeichen, mit dem der nächste Satz beginnt,
            // ein Umbruch oder ein Minus direkt vor dem nächsten Wort („-5 Grad“).
            var end = text[last..<next].firstIndex { $0.isNewline || !($0.isWhitespace || ".,;:!…–—-".contains($0)) } ?? next
            if end == next, next < text.endIndex, let space = text[last..<next].lastIndex(where: \.isWhitespace) { end = text.index(after: space) }
            var start = words[candidate.words.lowerBound].range.lowerBound
            if start > text.startIndex, text[text.index(before: start)] == "¡" { start = text.index(before: start) }
            return Command(kind: candidate.phrase.kind, start: start, wordsEnd: last, end: end)
        }
    }

    /// „neuer.de“ ist eine Adresse.
    private static let domains: Set = ["de", "com", "ch", "at", "it", "es", "net", "org", "eu", "fr", "io", "app"]
    /// Danach geht der Satz immer weiter.
    private static let openAbbreviations: Set = [
        "ca", "vgl", "bzw", "inkl", "exkl", "zzgl", "evtl", "ggf", "nr", "dr", "prof", "hr", "st", "sog", "abs", "kap", "approx", "vs", "mr", "mrs",
        "ms", "dra", "fig", "pag", "num", "sig", "sr", "sra", "ej", "ex",
    ]
    private static let closingAbbreviations: Set = ["usw", "etc", "ecc"]

    private static func isAbbreviation(_ word: String) -> Bool {
        word.count == 1 && word.first?.isLetter == true || openAbbreviations.contains(word) || closingAbbreviations.contains(word)
    }

    // MARK: Befehl oder Text?

    private struct Judge {
        let keys: [String]
        /// Vor jedem Wort, am Schluss eins mehr.
        let edges: [Edge]
        let candidates: [Candidate]

        /// „neue Zeile, neue Spalte, neuer Titel“ zählt etwas auf.
        private static let new: Set = ["neu", "neue", "neuer", "neues", "neuen", "neuem", "new", "nouveau", "nouvelle", "nouveaux",
                                       "nouvelles", "nouvel", "nuovo", "nuova", "nuovi", "nuove", "nuevo", "nueva", "nuevos", "nuevas"]
        private static let and: Set = ["und", "oder", "sowie", "and", "or", "et", "ou", "e", "ed", "o", "y", "u"]
        /// Damit beginnt nach „streich das,“ ein Nebensatz, der dazugehört: „Streich das, was du nicht brauchst.“
        private static let continues: Set = [
            "was", "wo", "womit", "wofur", "wenn", "falls", "weil", "dass", "damit", "bevor", "ehe", "sobald", "solange", "sofern", "sonst",
            "und", "oder", "aber", "denn", "da", "bitte", "nicht", "statt", "sondern", "danke",
            "what", "which", "if", "when", "because", "so", "and", "or", "but", "before", "unless", "until", "since", "otherwise", "please",
            "not", "thanks", "ce", "qui", "que", "si", "quand", "car", "parce", "et", "ou", "mais", "avant", "sinon", "merci", "s'il", "qu'il",
            "che", "cio", "se", "quando", "perche", "e", "o", "ma", "prima", "altrimenti", "per", "grazie",
            "lo", "cuando", "porque", "y", "pero", "antes", "por", "gracias",
        ]
        /// „Neue Zeile, bitte.“
        private static let polite: Set = [["bitte"], ["please"], ["s'il", "te", "plait"], ["s'il", "vous", "plait"], ["per", "favore"],
                                          ["per", "piacere"], ["por", "favor"]]
        private static let articles: Set = ["de", "du", "des", "di", "del", "vo", "von", "of", "the"]
        /// „Bullet point one is fine“ redet über einen Punkt, „nuovo punto vendita“ und „nouveau point de vente“ sind etwas anderes.
        private static let numbers: Set = ["one", "two", "three", "four", "five", "eins", "zwei", "drei", "vier", "funf", "1", "2", "3", "4", "5"]
        private static let compounds: Set = [
            "vendita", "ristoro", "luce", "acqua", "vista", "partenza", "arrivo", "domanda", "esclamativo", "incontro", "vente", "contact", "vue",
            "depart", "arrivee", "rencontre", "venta", "encuentro", "partida", "llegada",
        ]
        private static let determiners: Set = [
            "ein", "einen", "der", "den", "dieser", "diesen", "jeder", "jeden", "kein", "keinen", "mein", "dein", "sein", "ihr", "unser", "als", "wie",
            "a", "an", "the", "this", "that", "each", "every", "one", "no", "my", "your", "his", "her", "our", "their", "first", "last", "second", "another",
            "un", "une", "le", "la", "ce", "cette", "chaque", "mon", "ma", "ton", "ta", "son", "sa", "notre", "votre", "leur", "aucun", "aucune", "premier",
            "il", "lo", "questo", "ogni", "mio", "tuo", "suo", "nostro", "nessun", "el", "este", "cada", "mi", "tu", "su", "nuestro", "ningun", "como", "comme", "come", "as",
        ]
        /// So geht ein Satz über einen neuen Punkt weiter: „Neuer Punkt auf der Agenda ist …“
        private static let describes: Set = [
            "auf", "im", "in", "fur", "ist", "war", "ware", "sind", "am", "zum", "zur", "der", "bei", "von", "wird", "on", "for", "is", "was", "are",
            "about", "of", "sur", "pour", "est", "dans", "a", "au", "su", "per", "sul", "sulla", "nel", "nella", "sobre", "para", "es", "en", "del",
        ]

        var accepted: [Candidate] {
            let bullets = candidates.filter { $0.phrase.kind == .bullet && !$0.phrase.glued && $0.left.separates }
            let glued = candidates.filter(\.phrase.glued).count
            // „Nuovo punto vendita a Milano. Nuovo punto vendita a Roma.“ zählt keine Punkte auf.
            let items = bullets.compactMap { bullet in
                keys[bullet.words.upperBound...].prefix(2).first { !Self.articles.contains($0) }
            }
            let isList = bullets.count >= 2 && Set(items).count == items.count
            let wordings = Set(bullets.map(\.phrase.words))
            var listOpen = false
            /// Bis hierher ist vom Anfang an nur gestrichen worden: Das gilt dem vorigen Diktat.
            var leading = 0
            var result: [Int] = []
            for (n, candidate) in candidates.enumerated() {
                let follows = result.last.map { candidates[$0].words.upperBound == candidate.words.lowerBound } ?? false
                let accepted: Bool
                switch candidate.phrase.kind {
                case .paragraph, .line:
                    accepted = candidate.left.isolates && candidate.right.isolates && !isListed(candidate) && !(candidate.phrase.words == ["newline"] && candidate.left != .end)
                case .bullet:
                    if candidate.phrase.glued {
                        accepted = glued >= 2
                    } else if candidate.right.isolates || candidate.right == .colon {
                        // Ein einzelnes „Stichpunkt“ zwischen Kommas ist meist nur das Wort.
                        let isBare = isBare(candidate) && (candidate.left != .end || candidate.right == .colon)
                        accepted = candidate.left.separates && (bullets.count >= 2 || listOpen || !isListed(candidate) && !isBare)
                            || candidate.left == .none && isList && wordings.contains(candidate.phrase.words) && !isPartOfSentence(candidate)
                    } else {
                        // „Neuer Punkt Milch. Neuer Punkt Eier.“ – ohne Satzzeichen danach nur, wenn es wirklich eine Liste ist.
                        accepted = candidate.right == .none && candidate.left.separates && isList && !isDescribed(candidate)
                    }
                    listOpen = listOpen || accepted
                case .nextBullet:
                    accepted = listOpen && candidate.left.isolates && (candidate.right.isolates || candidate.right == .colon)
                case .deleteSentence, .deleteThat:
                    let isLeading = candidate.words.lowerBound == leading
                    let beforeItem = listOpen && candidates.indices.contains(n + 1) && candidates[n + 1].words.lowerBound == candidate.words.upperBound
                        && [.bullet, .nextBullet].contains(candidates[n + 1].phrase.kind)
                    accepted = deletes(candidate, follows: follows, isLeading: isLeading, beforeItem: beforeItem)
                    if accepted, isLeading { leading = candidate.words.upperBound }
                }
                if accepted { result.append(n) }
            }
            return withoutMentions(result).map { candidates[$0] }
        }

        /// Löschen ist der einzige Befehl, der etwas kostet – dafür gelten die strengsten Regeln: Er steht als eigener Satz da,
        /// oder danach kommt derselbe Satz noch einmal anders. „Der Kunde meinte gestern, streich das.“ bleibt stehen.
        private func deletes(_ candidate: Candidate, follows: Bool, isLeading: Bool, beforeItem: Bool) -> Bool {
            guard candidate.left.isolates, candidate.right.isolates else { return false }
            if beforeItem { return true }  // „Milch, neuer Punkt, Eier, streich das, neuer Punkt, Käse“
            let next = candidate.words.upperBound
            if candidate.right == .comma {
                guard segment(from: next).count >= 3, !Self.continues.contains(keys[next]) else { return false }
                if isLeading { return true }  // ob es das vorige Diktat berichtigt, zeigt sich erst dort
            } else if candidate.left == .end || follows {
                return true
            }
            guard next < keys.count else { return false }
            let start = candidate.words.lowerBound
            return DictationCommands.corrects(keys[next..<sentenceEnd(from: next)], keys[sentenceStart(before: start)..<start])
        }

        /// Wer mehrere Befehle nur erwähnt („Es gibt neuer Absatz, neue Zeile und streich das“), will keinen davon.
        private func withoutMentions(_ accepted: [Int]) -> [Int] {
            var accepted = accepted
            while true {
                let kept = accepted.filter { n in
                    ![(n - 1, candidates[n].left), (n + 1, candidates[n].right)].contains { other, edge in
                        guard edge == .comma, candidates.indices.contains(other), !accepted.contains(other) else { return false }
                        let between = other < n ? candidates[other].words.upperBound..<candidates[n].words.lowerBound
                                                : candidates[n].words.upperBound..<candidates[other].words.lowerBound
                        return between.isEmpty || (between.count == 1 && Self.and.contains(keys[between.lowerBound]))
                    }
                }
                if kept.count == accepted.count { return kept }
                accepted = kept
            }
        }

        private func isListed(_ candidate: Candidate) -> Bool {
            let after = segment(from: candidate.words.upperBound)
            let before = segment(until: candidate.words.lowerBound)
            if candidate.right == .comma, Self.polite.contains(Array(keys[after])) { return true }
            // Über ein Satzende hinweg nur ganz kurz: „Neue Spalte. Neue Zeile. Neuer Titel.“
            return isSibling(before) && (candidate.left != .end || before.count <= 2)
                || isSibling(after) && (candidate.right != .end || after.count <= 2)
                || candidate.right != .end && endsList(after)
        }

        private func isSibling(_ segment: Range<Int>) -> Bool {
            var words = segment
            if let first = words.first, Self.and.contains(keys[first]) { words = words.dropFirst() }
            guard let first = words.first, words.count <= 2, Self.new.contains(keys[first]) else { return false }
            return !candidates.contains { $0.words == words }
        }

        /// „… oder Tabelle.“
        private func endsList(_ segment: Range<Int>) -> Bool {
            guard let first = segment.first, Self.and.contains(keys[first]), segment.count <= 3 else { return false }
            return edges[segment.upperBound] == .end
        }

        private func isDescribed(_ candidate: Candidate) -> Bool {
            let next = keys[candidate.words.upperBound...].prefix(2)
            guard let first = next.first else { return false }
            return Self.describes.contains(first) || isBare(candidate) && Self.numbers.contains(first)
                || next.first { !Self.articles.contains($0) }.map(Self.compounds.contains) == true
        }

        /// „Wir brauchen noch neuer Punkt, Milch, neuer Punkt, Eier“: Vor dem ersten fehlt oft das Satzzeichen. „Das ist ein neuer
        /// Punkt, …“ bleibt ein Satz.
        private func isPartOfSentence(_ candidate: Candidate) -> Bool {
            candidate.words.lowerBound == 0 || Self.determiners.contains(keys[candidate.words.lowerBound - 1])
        }

        /// „Stichpunkt“ und „bullet point“ ohne „neuer“ davor.
        private func isBare(_ candidate: Candidate) -> Bool { !Self.new.contains(keys[candidate.words.lowerBound]) }

        /// Die Wörter bis zum nächsten Satzzeichen.
        private func segment(from start: Int) -> Range<Int> {
            guard start < keys.count else { return start..<start }
            var end = start + 1
            while end < keys.count, !edges[end].separates { end += 1 }
            return start..<end
        }

        private func segment(until end: Int) -> Range<Int> {
            guard end > 0 else { return end..<end }
            var start = end - 1
            while start > 0, !edges[start].separates { start -= 1 }
            return start..<end
        }

        private func sentenceEnd(from start: Int) -> Int {
            var end = start + 1
            while end < keys.count, edges[end] != .end { end += 1 }
            return end
        }

        private func sentenceStart(before end: Int) -> Int {
            var start = end
            while start > 0, edges[start] != .end || start == end { start -= 1 }
            return start
        }
    }

    // MARK: Sätze

    /// Danach steht eine Ordnungszahl oft mit Punkt: „am 3. Mai“, „im 2. Stock“.
    private static let numbered: Set = ["januar", "janner", "februar", "marz", "april", "mai", "juni", "juli", "august", "september",
                                      "oktober", "november", "dezember", "quartal", "jahrhundert", "stock", "etage", "platz", "klasse", "liga",
                                      "kapitel", "geburtstag", "halbjahr", "semester", "weltkrieg", "og", "obergeschoss",
                                      "mannschaft", "fc", "auflage", "runde", "advent", "bundesliga"]
    private static let currencies: Set = ["euro", "franken", "dollar", "eur", "chf", "usd"]

    /// Ohne den letzten Satz und die Leerzeichen davor. Umbrüche und das Zeichen einer Aufzählung bleiben, damit dort
    /// weitergesprochen werden kann. Immer ein Anfang von `text`.
    static func withoutLastSentence(_ text: String, language: String = "auto") -> String {
        var end = text.endIndex
        var lineStart = end
        // Leere Zeilen und leere Aufzählungspunkte am Schluss zählen nicht.
        while true {
            while end > text.startIndex, text[text.index(before: end)].isWhitespace { end = text.index(before: end) }
            guard end > text.startIndex else { return "" }
            lineStart = text[..<end].lastIndex(where: \.isNewline).map(text.index(after:)) ?? text.startIndex
            if text[lineStart..<end] == "-" { end = lineStart } else { break }
        }
        let contentStart = text[lineStart..<end].hasPrefix(bullet) ? text.index(lineStart, offsetBy: bullet.count) : lineStart

        let line = String(text[contentStart..<end])
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = line
        if language != "auto" { tokenizer.setLanguage(NLLanguage(rawValue: language)) }
        let found = tokenizer.tokens(for: line.startIndex..<line.endIndex).map(\.lowerBound) + missedStarts(in: line)
        let starts = found.sorted().filter { start in
            let before = line[..<start].reversed().drop(while: \.isWhitespace)
            guard before.first == "." else { return true }
            let last = TextCleanup.fold(String(before.dropFirst().prefix { $0.isLetter || $0.isNumber }.reversed()))
            if openAbbreviations.contains(last) { return false }
            let next = TextCleanup.fold(String(line[start...].prefix { $0.isLetter }))
            if ["mio", "mrd"].contains(last), currencies.contains(next) { return false }
            // „am 3. | Mai“ ist kein neuer Satz, „… im Jahr 2026. | Juni ist …“ schon.
            guard let number = Int(last), (1...31).contains(number) else { return true }
            // Auch „am 3. | 5. 2026“, aber nicht „… ist um 10. | 20 Leute kommen.“
            return !numbered.contains(next) && line[start...].range(of: #"^(\d{1,2}\.|\d{4}\b)"#, options: .regularExpression) == nil
        }
        let kept = line[..<(starts.last ?? line.startIndex)].count
        let cut = text.index(contentStart, offsetBy: kept)
        var result = text[..<cut]
        while cut > contentStart, result.last?.isWhitespace == true { result.removeLast() }
        return String(result)
    }

    /// Satzanfänge, die macOS übersieht: „… fertig. iPhone 17 kommt“, „… geht. www.steno.de“, „Moment … Dann“, „Bien. Mira la pág. 5“.
    private static let missedStart = try! NSRegularExpression(
        pattern: #"[.!?…]\s+(?=\p{Ll}+\p{Lu}|www\.|https?:)|…\s+(?=[¿¡„«]?\p{Lu})|(\p{L}{3,})\.\s+(?=\p{Lu})"#)
    /// Danach steht oft ein großes Hauptwort: „max. Preis“, „Goethestr. Köln“.
    private static let beforeNouns: Set = ["max", "min", "mind", "inc", "tel", "bspw", "allg", "gem", "geb", "abt", "std", "univ", "dipl", "ing", "med", "str",
                                           "exc", "avda", "dott", "avv", "mme", "mlle"]

    private static func missedStarts(in line: String) -> [String.Index] {
        missedStart.matches(in: line, range: NSRange(line.startIndex..., in: line)).compactMap { match in
            if let word = Range(match.range(at: 1), in: line).map({ TextCleanup.fold(String(line[$0])) }),
               openAbbreviations.contains(word) || beforeNouns.contains(word) || word.hasSuffix("str") { return nil }
            return Range(match.range, in: line)?.upperBound
        }
    }

    // MARK: Schreiben

    private static func capitalized(_ text: String) -> String {
        let word = text.prefix { !$0.isWhitespace }
        // „iPhone“, „www.steno.de“ und „a@b.de“ bleiben.
        guard word.allSatisfy({ !$0.isUppercase && $0 != "@" }), !word.dropLast().contains(".") else { return text }
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    /// Der Text, wie er nach und nach entsteht.
    private struct Page {
        let language: String
        /// „Streich das“ vom Anfang der Aufnahme, wörtlich.
        private var spokenFirst = ""
        private var body = ""
        /// Der Stand vor dem letzten Umbruch, solange danach noch nichts gesagt wurde.
        private var beforeBreak: String?
        private var startsSentence = true
        private var hasRun = false
        private var hasWritten = false

        init(language: String) { self.language = language }

        var finished: String {
            var page = self
            page.closeItem()
            guard !page.spokenFirst.isEmpty else { return page.body }
            // Bleibt lesbar, falls es nichts zu streichen gibt.
            if page.body.isEmpty || page.body.first?.isNewline == true {
                page.spokenFirst = page.spokenFirst.trimmingCharacters(in: CharacterSet(charactersIn: " ,;–—-"))
            }
            return page.spokenFirst + page.body
        }

        mutating func write(_ raw: Substring) {
            var text = raw.trimmingCharacters(in: .whitespaces)
            guard text.contains(where: { $0.isLetter || $0.isNumber }) else {
                // Nur Satzzeichen, etwa eine Klammer, die noch zum Satz davor gehört.
                if text.contains(where: { !$0.isPunctuation }) {
                    put(text)  // ein Emoji, „+“
                } else if !text.isEmpty, !hasRun {
                    body += text
                }
                return
            }
            if hasRun, startsSentence { text = DictationCommands.capitalized(text) }
            put(text)
        }

        private mutating func put(_ text: String) {
            if let last = body.last, !last.isWhitespace { body += " " }
            body += text
            beforeBreak = nil
            startsSentence = false
            hasWritten = true
        }

        mutating func run(_ kind: Kind, spoken: Substring) {
            hasRun = true
            if !kind.deletes { dropEmptyItem() }
            switch kind {
            case .paragraph:
                let keepsCase = closeLine(completing: true)
                let before = body
                body += body.hasSuffix("\n") ? "\n" : "\n\n"
                beginLine(after: before, startsSentence: !keepsCase)
            case .line:
                let keepsCase = closeLine(completing: false)
                let before = body
                body += "\n"
                beginLine(after: before, startsSentence: !keepsCase)
            case .bullet, .nextBullet:
                let wasItem = isItem
                if dropComma(), !wasItem, !line.contains(":") { body += ":" }
                closeItem()
                let before = body
                body += (body.hasSuffix("\n") ? "" : "\n") + bullet
                beginLine(after: before, startsSentence: true)
            case .deleteThat, .deleteSentence:
                if kind == .deleteThat, let before = beforeBreak {
                    body = before
                    beforeBreak = nil
                } else if body.contains(where: { $0.isLetter || $0.isNumber }) {
                    dropComma()
                    body = withoutLastSentence(body, language: language)
                    beforeBreak = nil
                } else if !hasWritten, body.isEmpty {
                    spokenFirst += spoken
                    startsSentence = !spoken.trimmingCharacters(in: .whitespaces).hasSuffix(",")
                    return
                }
                startsSentence = body.last.map { $0.isWhitespace || ".!?…".contains($0) } ?? true
            }
        }

        private mutating func beginLine(after before: String, startsSentence: Bool) {
            beforeBreak = before
            self.startsSentence = startsSentence
        }

        private var line: Substring { body[(body.lastIndex(where: \.isNewline).map(body.index(after:)) ?? body.startIndex)...] }
        private var isItem: Bool { line.hasPrefix(bullet) }

        /// Ein Punkt, zu dem nichts gesagt oder alles gestrichen wurde.
        private mutating func dropEmptyItem() {
            guard line == bullet, body.count > bullet.count else { return }
            body.removeLast(bullet.count + 1)
        }

        /// Das Komma vor dem Befehl kommt von der Sprechpause. true: Es stand eins da.
        @discardableResult
        private mutating func dropComma() -> Bool {
            let end = body.lastIndex { !$0.isWhitespace }
            guard let end, ",;–—-".contains(body[end]), line.contains(where: { $0.isLetter || $0.isNumber }) else { return false }
            body.removeSubrange(end...)
            while body.last == " " { body.removeLast() }
            return true
        }

        /// true: Nach einer deutschen Anrede geht es klein weiter („Hallo Peter,“).
        private mutating func closeLine(completing: Bool) -> Bool {
            closeItem()
            guard !isItem else { return false }
            let greeting = Greeting(line, language: language)
            if body.last == ",", greeting != nil { return greeting == .german }
            if dropComma(), completing, line.split(separator: " ").count >= 4 { body += "." }
            return false
        }

        /// Ein kurzer Aufzählungspunkt endet ohne Punkt.
        private mutating func closeItem() {
            guard isItem else { return }
            dropComma()
            guard body.last == ".", !body.hasSuffix(".."), withoutLastSentence(String(line), language: language) == bullet else { return }
            // „usw.“ und „z. B.“ behalten ihren.
            let last = line.split(separator: " ").last?.lowercased() ?? ""
            if !["usw.", "etc.", "bzw.", "ecc.", "b."].contains(last) { body.removeLast() }
        }
    }

    /// Anrede und Gruß behalten ihr Komma.
    private enum Greeting {
        case german, other

        private static let germanWords: Set = ["hallo", "moin", "servus", "gruezi", "liebe", "lieber", "liebes", "guten", "hoi", "sali", "salu"]
        private static let otherWords: Set = ["hi", "hey", "hello", "dear", "good", "bonjour", "bonsoir", "salut", "cher", "chere", "madame", "monsieur",
                                          "ciao", "buongiorno", "buonasera", "gentile", "caro", "cara", "salve", "hola", "buenos", "buenas",
                                          "querido", "querida", "estimado", "estimada"]
        private static let closings: Set = ["regards", "best", "sincerely", "cheers", "cordialement", "saluti", "saludos", "saludo"]
        private static let thanks: Set = ["thank you", "thanks", "many thanks", "bien a vous", "un abrazo"]

        init?(_ line: Substring, language: String) {
            let words = TextCleanup.fold(String(line)).split { !$0.isLetter }.map(String.init)
            guard let first = words.first, let last = words.last, words.count <= 8 else { return nil }
            if Self.germanWords.contains(first) && !words.contains("ist") || first == "sehr" && words.count > 1 && words[1].hasPrefix("geehrt") {
                guard !last.hasPrefix("gru") || last == "gruezi" else { return nil }  // „Liebe Grüße“ steht ohne Komma
                self = .german
            } else if Self.otherWords.contains(first) || Self.closings.contains(last) || Self.thanks.contains(words.joined(separator: " ")) {
                self = language == "de" ? .german : .other  // „Hi Peter,“
            } else {
                return nil
            }
        }
    }
}

extension DictationCommands.Kind {
    var deletes: Bool { self == .deleteSentence || self == .deleteThat }
}
