import Foundation

/// Was beim Sprechen Beiwerk ist und was trotz gleichen Klangs etwas heißt – je Sprache, klein und ohne Akzente (`TextCleanup.fold`).
enum PolishWords {
    /// Reine Zögerlaute („äh“, „ääähm“, „uhm“, „euh“): in keiner der fünf Sprachen ein Wort, deshalb auch ohne Vorschlag des Modells
    /// weg. Mit Akzent verglichen, denn „Ah, okay“ und 5 Ohm bleiben stehen.
    static func isHesitation(_ word: String, _ language: String) -> Bool {
        word.wholeMatch(of: hesitation) != nil || (language == "en" && word.lowercased() == "erm")
    }

    nonisolated(unsafe) private static let hesitation = #/(?:[äö]+(?:h+m*|m+)|e+h+m+|u+h+m*|u+m{2,}|e+u+h+m*|h+m{2,})/#.ignoresCase()

    /// Gefüllte Pausen, die in einer anderen Sprache ein Wort sind („um drei“, „eh klar“, „él“): nur auf Vorschlag.
    private static let pauses: [String: Set<String>] = [
        "en": ["er", "eh", "hm"], "de": ["hm", "mh"], "fr": ["heu", "eh", "hm"],
        "it": ["eh", "mm", "hm"], "es": ["eh", "em", "mm", "hm"],
    ]

    static func isPause(_ word: String, _ language: String) -> Bool { pauses[language]?.contains(word) ?? false }

    /// Füllwörter, die wegfallen dürfen, wenn das Modell sie streicht. `anywhere`: überall. `apart`: nur zwischen Kommas oder am
    /// Satzanfang vor einem Komma. `opening`: nur am Satzanfang; im Satz heißen sie etwas („also“ = deshalb).
    struct Fillers {
        var anywhere: [[String]] = []
        var apart: [[String]] = []
        var opening: [[String]] = []
    }

    static func fillers(_ language: String) -> Fillers { fillers[language] ?? Fillers() }

    private static let fillers: [String: Fillers] = [
        "de": Fillers(anywhere: split(["halt", "sozusagen"]),
                      apart: split(["ne", "wie gesagt", "sag ich mal", "sagen wir mal", "ich sag mal", "weisst du", "ich mein", "genau", "also"]),
                      opening: split(["also", "ja", "naja", "na ja", "gut", "so", "ja also", "also ja", "tja", "nun", "nun ja", "okay", "ok"])),
        "en": Fillers(apart: split(["like", "you know", "i mean", "basically", "literally"]),
                      opening: split(["so", "well", "okay", "ok", "anyway", "yeah", "so yeah"])),
        "fr": Fillers(apart: split(["du coup", "en fait", "quoi", "ben", "voila", "disons", "tu vois", "vous voyez", "genre", "hein", "tu sais"]),
                      opening: split(["alors", "bon", "ben", "bah", "bon ben", "du coup", "alors du coup", "donc"])),
        "it": Fillers(apart: split(["cioe", "diciamo", "insomma", "ecco", "tipo", "praticamente", "sai"]),
                      opening: split(["allora", "beh", "dunque", "ecco", "va bene", "insomma"])),
        "es": Fillers(apart: split(["o sea", "digamos", "este", "en plan", "sabes", "pues"]),
                      opening: split(["bueno", "pues", "bueno pues", "entonces", "a ver", "vale", "mira"])),
    ]

    /// Doppelt, aber richtig so: „der Mann, der der Firma hilft“, „nous nous voyons“, „that that“, „sehr sehr“.
    static let doubles: Set<String> = [
        "der", "die", "das", "dem", "den", "um", "sie", "sehr", "ganz", "viel", "viele", "so", "nein", "ja", "nie", "weit", "lange",
        "that", "had", "very", "really", "so", "no", "yes", "much", "many", "far", "long", "bye", "do", "is",
        "her", "will", "on", "in", "to", "for", "of", "it", "was", "zu", "auf", "an", "aus", "ab", "vor", "nach", "mit", "ein", "um",
        "ist", "hat", "sind", "war", "waren", "habe", "haben", "kann", "wird", "will", "soll", "muss", "sono", "ho", "es", "para",
        "bene", "nous", "vous", "tres", "non", "oui", "si", "molto", "piano", "piu", "muy", "mucho", "bla", "ha", "tick", "knock", "chop", "zack", "hopp",
    ]

    /// Doppelt immer ein Versehen, auch ohne Vorschlag des Modells: „ob ob wir“. Es fehlt alles, was mit fehlendem Komma richtig sein
    /// kann: „was mir wichtig ist ist …“, „lege ich bei bei Fragen“, „von von der Leyen“, „el autobús para para …“.
    static func isStutter(_ word: String, _ language: String) -> Bool { stutters[language]?.contains(word) ?? false }

    private static let stutters: [String: Set<String>] = [
        "de": ["ich", "wir", "und", "dass", "ob", "weil", "wenn", "im", "am", "vom", "zum", "zur", "beim", "für"],
        "en": ["i", "we", "they", "the", "an", "and", "if", "my", "our", "their", "i'm", "we're", "it's", "that's", "because", "but"],
        "fr": ["je", "j'ai", "il", "elle", "ils", "les", "une", "et", "dans", "c'est", "du", "des"],
        "it": ["io", "gli", "una", "di", "del", "della", "per", "con", "e"],
        "es": ["yo", "el", "los", "las", "y", "por", "en", "del"],
    ]
    /// Diese nur am Anfang eines Teilsatzes: „So do I I think“ sind zwei Sätze ohne Punkt.
    static let subjectStutters: Set<String> = ["ich", "wir", "i", "we", "they", "je", "il", "elle", "ils", "c'est", "it's", "that's", "io", "yo"]

    /// Damit kann kein Teilsatz enden: Streicht das Modell es, gilt das auch mit Komma dazwischen („les, les pénalités“) – anders als
    /// bei „vor, vor dem Termin“ und „10 am, am I right“.
    static func isOpenEnded(_ word: String, _ language: String) -> Bool { openEnded.contains(word) && !(word == "am" && language == "en") }

    private static let openEnded: Set<String> = [
        "eine", "einen", "einem", "im", "am", "vom", "zum", "zur", "beim", "ins", "und", "oder", "dass", "ob", "weil", "wenn", "mein", "meine", "meinen", "unser", "unsere",
        "für", "the", "and", "or", "my", "your", "our", "their", "because", "le", "les", "des", "du", "de", "mon", "ma", "mes", "ton", "ta", "tes",
        "son", "sa", "ses", "notre", "votre", "nos", "vos", "et", "que", "gli", "del", "della", "dei", "di", "che", "per", "con", "nel", "nella", "al", "alla",
        "el", "los", "las", "en", "por", "hasta", "mi", "su",
    ]

    /// Steht das vor einem Wort, beginnt damit trotzdem noch ein Teilsatz: „aber ich, ich weiß“.
    static let connectors: Set<String> = ["aber", "denn", "dass", "weil", "but", "because", "mais", "ma", "pero"]

    /// Damit setzt sich ein Satz fort, den Whisper zu früh beendet hat („Das ist gut. Weil wir …“). „Wenn“ fehlt mit Absicht: „Wir liefern
    /// nicht. Wenn du willst, rufe ich an.“
    static let continuations: Set<String> = [
        "weil", "denn", "dass", "sodass", "damit", "sondern", "aber", "und", "oder", "because", "which", "but", "and", "or", "mais", "parce", "car", "et", "ou",
        "ma", "perche", "e", "o", "pero", "porque", "y", "sino",
    ]

    /// Damit beginnt eine Frage. Im Deutschen zählt auch das Verb vor dem Fürwort: „Kommst du …“.
    static let questionStarts: Set<String> = [
        "wer", "was", "wann", "wo", "wie", "warum", "wieso", "weshalb", "wohin", "woher", "welche", "welcher", "welches", "welchen", "wem", "wen",
        "who", "what", "when", "where", "why", "how", "which", "can", "could", "would", "will", "do", "does", "did", "is", "are", "have", "has", "should", "shall",
        "qui", "quand", "comment", "pourquoi", "combien", "quel", "quelle", "quels", "quelles", "est-ce", "chi", "quando", "dove", "perche", "quanto", "quanti",
        "quale", "quali", "quien", "cuando", "donde", "cuanto", "cuantos", "cual",
    ]
    static let pronouns: Set<String> = ["ich", "du", "er", "sie", "es", "wir", "ihr", "man"]

    /// Danach hieße „halt“ etwas: „Er macht halt an der Grenze“.
    static let makes: Set<String> = ["mach", "mache", "machst", "macht", "machen", "machte", "machten", "gemacht"]

    /// Damit bricht ein Satzanfang mitten drin ab: „wir sollten, wir müssen“.
    static let unfinished: Set<String> = [
        "bin", "ist", "sind", "war", "habe", "hab", "hat", "haben", "wird", "werden", "wurde", "wurden", "kann", "konnen", "konnte", "konnten", "soll", "sollte", "sollten",
        "will", "wollte", "wollten", "der", "die", "das", "den", "dem", "ein", "eine", "einen", "mit", "von", "zu", "is", "are", "was", "were", "have", "has", "had", "can", "could",
        "should", "would", "the", "a", "to", "suis", "sont", "ai", "est", "le", "la", "les", "un", "une", "de", "ho", "sono", "il", "di", "he", "es", "son", "el", "los", "las",
    ]

    /// Damit leitet jemand ein, dass das eben Gesagte nicht gilt.
    static func repairs(_ language: String) -> [[String]] { (repairs[language] ?? []) + common }

    /// Wie deutlich eine Korrektur angesagt sein muss, damit das Alte wegfällt.
    enum Announcement {
        /// „20.000 nein Quatsch 30.000“: heißt nie etwas anderes. Nur, wenn das Modell es auch so sieht: „Am Montag Korrektur, am Dienstag Abgabe“.
        case alone
        /// „am Dienstag, nein am Mittwoch“: nach einem Satzzeichen.
        case after
        /// „el martes, no, el miércoles“: zwischen zwei Satzzeichen. „El martes, no el miércoles“ sagt das Gegenteil.
        case enclosed
    }

    /// `agreed`: Das Sprachmodell hält es auch für eine Korrektur.
    static func announcement(_ marker: [String], agreed: Bool) -> Announcement {
        guard agreed || ["nein", "nee", "anzi", "digo"].contains(marker[0]) else { return .enclosed }
        if marker.count > 1 { return ["no no", "non non", "ich mein", "ich meine", "i mean"].contains(marker.joined(separator: " ")) ? .after : .alone }
        if ["quatsch", "sorry", "pardon", "perdon", "scusa", "korrektur", "entschuldigung", "verzeihung"].contains(marker[0]) { return .alone }
        if ["no", "non"].contains(marker[0]) { return .enclosed }
        return .after
    }

    /// Kann auch etwas anderes einleiten: „um drei, Moment, zwei Leute fehlen noch“.
    static func isVague(_ marker: [String]) -> Bool { marker.count == 1 && ["moment", "wait", "actually", "rather", "stopp"].contains(marker[0]) }

    /// Gehört hinter einer Zahl noch zu ihr.
    static let measures: Set<String> = ["uhr", "euro", "euros", "prozent", "percent", "pourcent", "o'clock", "heures", "pm", "am", "dollar", "dollars", "franken"]
    /// Steht so etwas gleich nach einer Zeitangabe, beginnt mit ihr ein neuer Satz.
    static let verbs: Set<String> = [
        "bin", "ist", "sind", "war", "waren", "habe", "hab", "hat", "haben", "hatte", "hatten", "wird", "werden", "kann", "konnen", "konnte", "muss", "mussen", "soll", "sollen", "will", "wollen",
        "geht", "ging", "kommt", "kommen", "kam", "gibt", "gab", "bist", "seid", "fahren", "gehen", "is", "are", "was", "were", "has", "have", "can", "will",
    ]
    static let conjunctions: Set<String> = ["und", "oder", "sowie", "and", "or", "et", "ou", "e", "o", "y"]
    /// Daneben ist „mm“ ein Maß.
    static let units: Set<String> = ["m", "cm", "dm", "km", "ml", "cl", "l", "g", "kg", "mg", "mm", "inch", "zoll"]

    private static let common = split(["sorry", "no", "nein", "non", "pardon", "korrektur", "correction"])
    private static let repairs: [String: [[String]]] = [
        "de": split(["nein", "nee", "ne warte", "nee warte", "nein warte", "ach nein", "ach ne", "ach nee", "quatsch", "ach quatsch", "ne quatsch", "nein quatsch", "nein moment",
                     "moment", "moment nein", "stopp", "ich meine", "ich mein", "ich meinte", "besser gesagt", "vielmehr", "beziehungsweise nein",
                     "entschuldigung", "verzeihung", "nein entschuldigung", "tschuldigung", "sorry nein", "nein sorry", "quatsch nein", "halt nein", "nein halt", "nein ich meine", "nein ich mein"]),
        "en": split(["i mean", "sorry", "no sorry", "sorry no", "no wait", "wait no", "wait", "actually no", "no actually", "actually", "or rather",
                     "rather", "scratch that", "no scratch that", "make that", "correction", "no i mean"]),
        "fr": split(["non pardon", "pardon", "non", "enfin non", "je veux dire", "ou plutot", "plutot", "non attends", "non non", "excusez moi", "desole"]),
        "it": split(["no", "scusa", "no scusa", "scusate", "anzi", "no anzi", "anzi no", "volevo dire", "cioe no", "no aspetta", "pardon"]),
        "es": split(["no", "perdon", "no perdon", "digo", "quiero decir", "mejor dicho", "no espera", "no no"]),
    ]

    private static func split(_ list: [String]) -> [[String]] {
        list.map { $0.split(separator: " ").map(String.init) }.sorted { $0.count > $1.count }
    }

    /// Kleine Wörter ohne eigene Aussage. Nur aus ihnen darf ein ohne Ansage abgebrochener Satzanfang bestehen („wir sollten, wir müssen“).
    static let small: Set<String> = [
        "ich", "du", "er", "es", "wir", "man", "mir", "mich", "dir", "dich", "uns", "euch", "ein", "eine", "einen", "einem", "einer", "der", "die", "das",
        "dem", "den", "des", "und", "dass", "ob", "weil", "wenn", "als", "wie", "was", "da", "dann", "mit", "von", "vom", "zu", "zum", "zur", "in", "im",
        "an", "am", "auf", "fur", "bei", "beim", "nach", "aus", "uber", "um", "bin", "ist", "sind", "war", "habe", "hab", "hat", "haben", "wird", "werden",
        "wurde", "wurden", "mein", "meine", "dein", "deine", "sein", "seine", "unser", "unsere", "ihm", "ihn", "diese", "dieser", "dieses", "diesen", "diesem",
        "nur", "so", "mal", "doch", "schon", "vor", "durch", "gegen", "bis", "seit", "ab", "kann", "konnen", "konnte", "konnten", "soll", "sollte", "sollten", "will", "wollte", "wollten", "noch", "auch", "hier",
        "i", "you", "he", "she", "it", "we", "they", "the", "a", "an", "and", "to", "of", "on", "at", "for", "with", "is", "are", "was", "were",
        "be", "have", "has", "had", "can", "could", "should", "would", "if", "that", "this", "there", "i'm", "i'll", "i've", "we're", "we'll", "we've", "it's", "you're", "they're", "he's", "she's", "that's", "what", "how",
        "my", "your", "our", "their", "his", "her", "its", "in", "by", "from", "as", "been",
        "je", "tu", "il", "elle", "on", "nous", "vous", "ils", "le", "la", "les", "un", "une", "de", "du", "des", "et", "que", "qui", "a", "au", "est",
        "suis", "sont", "ai", "as", "ont", "pour", "dans", "sur", "avec", "ce", "c'est", "j'ai", "me", "te", "se", "mon", "ma", "mes", "ton", "ta", "tes", "son", "sa", "ses", "nos", "notre", "votre", "vos", "leur", "lui", "y",
        "io", "lo", "gli", "i", "uno", "una", "di", "del", "della", "che", "e", "ho", "ha", "sono", "per", "con", "da", "al", "alla", "nel", "il", "ci", "vi", "si", "mi", "ti", "mio", "mia", "sul", "nella", "finche", "se",
        "yo", "el", "los", "las", "y", "en", "he", "es", "son", "para", "por", "se", "su", "mi", "lo", "le", "nos", "me", "te", "hasta", "del", "al", "con",
    ]

    /// Dürfen klein werden, wenn der Punkt davor wegfällt. Anreden („Sie“, „Ihr“) fehlen mit Absicht: Klein hießen sie etwas anderes.
    static let lowercased: Set<String> = small.union([
        "aber", "oder", "denn", "also", "damit", "sodass", "obwohl", "wahrend", "bevor", "nachdem", "sondern", "bis", "seit", "welche", "welcher",
        "welches", "wobei", "weshalb", "deshalb", "but", "or", "so", "because", "which", "who", "when", "while", "where", "mais", "ou", "donc", "car", "parce",
        "quand", "ma", "o", "perche", "quando", "pero", "porque", "cuando", "como",
    ]).subtracting(["i"])

    /// Hier beginnt nach einem Zögern meist ein neuer Teilsatz („…, äh, das ist aber …“): Das Komma davor bleibt, außer nach einem
    /// kleinen Wort („Das ist, äh, das Projekt“).
    static let clauseStarts: Set<String> = [
        "ich", "du", "er", "wir", "ihr", "das", "da", "dann", "und", "oder", "wer", "wie", "wo", "wann", "warum", "bitte", "i", "you", "he", "she", "we", "they", "it",
        "it's", "i'm", "that's", "there", "and", "or", "who", "please", "je", "tu", "il", "elle", "on", "nous", "vous", "c'est", "et", "ou", "qui", "io", "lui", "lei", "noi",
        "e", "o", "che", "chi", "yo", "ella", "nosotros", "y", "que", "quien", "solo",
        "nein", "nee", "moment", "quatsch", "no", "wait", "sorry", "non", "pardon", "scusa", "perdon",
    ]

    /// „fünf“, „twenty-five“, „fünfundzwanzig“.
    static func isNumber(_ word: String) -> Bool {
        numbers.contains(word) || word.split(separator: "-").contains { numbers.contains(String($0)) }
            || word.contains("und") && ["zig", "ssig"].contains { word.hasSuffix($0) }
    }

    /// Verbindet nur, was danach kommt: Hier bricht beim Suchen nach Worten ein Satz ab, und dahinter gehört kein Komma.
    static func joins(_ word: String) -> Bool { small.contains(word) || lowercased.contains(word) }

    /// Danach kann ein Füllwort am Satzanfang stehen, auch ohne Komma: „Also wir müssen …“.
    static let subjects: Set<String> = [
        "ich", "wir", "du", "das", "es", "i", "we", "you", "the", "je", "on", "nous", "il", "le", "la", "io", "yo", "creo", "el",
    ]

    /// Leiten einen Nebensatz oder Gegensatz ein: Das Komma davor bleibt.
    static let clauses: Set<String> = [
        "aber", "sondern", "denn", "weil", "dass", "ob", "wenn", "obwohl", "damit", "sodass", "bevor", "nachdem", "wahrend", "but", "because", "although", "which",
        "mais", "car", "parce", "ma", "perche", "pero", "porque", "aunque", "sino", "anche",
    ]

    /// Klein und groß verschieden gemeint: Hier wird nie ein neuer Satz begonnen, sonst würde aus „sie“ ein „Sie“.
    static let addressing: Set<String> = ["sie", "ihr", "ihre", "ihren", "ihrem", "ihrer", "ihres", "ihnen", "lei", "loro"]

    /// Danach gehört der Punkt zum Wort und beendet keinen Satz.
    static let abbreviations: Set<String> = [
        "dr", "prof", "nr", "st", "hr", "fr", "bzw", "ca", "vs", "abs", "art", "mio", "mrd", "tel", "str", "inkl", "ggf", "evtl", "vgl", "zb", "dh", "ua",
        "mr", "mrs", "ms", "jr", "sr", "no", "approx", "mme", "mlle", "dott", "sig", "sigra", "ing", "avv", "sra", "srta", "dra", "ud", "uds",
        "jan", "feb", "apr", "aug", "sep", "sept", "okt", "nov", "dez", "max", "min", "geb", "gem", "zzgl", "exkl", "bspw", "sog", "allg", "dipl", "med", "jur",
    ]

    static let weekdaysAndMonths: Set<String> = [
        "montag", "dienstag", "mittwoch", "donnerstag", "freitag", "samstag", "sonnabend", "sonntag", "januar", "februar", "marz", "april", "mai", "juni", "juli",
        "august", "september", "oktober", "november", "dezember", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "january",
        "february", "march", "may", "june", "july", "october", "december", "lundi", "mardi", "mercredi", "jeudi", "vendredi", "samedi", "dimanche",
        "janvier", "fevrier", "mars", "avril", "juin", "juillet", "aout", "septembre", "octobre", "novembre", "decembre", "lunedi", "martedi", "mercoledi",
        "giovedi", "venerdi", "sabato", "domenica", "gennaio", "febbraio", "marzo", "aprile", "maggio", "giugno", "luglio", "agosto", "settembre", "ottobre",
        "novembre", "dicembre", "lunes", "martes", "miercoles", "jueves", "viernes", "sabado", "domingo", "enero", "febrero", "abril", "mayo", "junio", "julio",
        "septiembre", "octubre", "noviembre", "diciembre", "heute", "morgen", "ubermorgen", "gestern", "today", "tomorrow", "yesterday", "demain", "hier",
        "aujourd'hui", "domani", "oggi", "ieri", "manana", "hoy", "ayer", "morgens", "mittags", "abends", "vormittag", "nachmittag", "abend",
    ]

    static let numbers: Set<String> = [
        "null", "eins", "zwei", "drei", "vier", "funf", "sechs", "sieben", "acht", "neun", "zehn", "elf", "zwolf", "dreizehn", "vierzehn", "funfzehn", "sechzehn",
        "siebzehn", "achtzehn", "neunzehn", "zwanzig", "dreissig", "vierzig", "funfzig", "sechzig", "siebzig", "achtzig", "neunzig", "hundert", "tausend",
        "halb", "viertel", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "thirteen", "fourteen",
        "fifteen", "sixteen", "seventeen", "eighteen", "nineteen", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety", "hundred",
        "thousand", "deux", "trois", "quatre", "cinq", "sept", "huit", "neuf", "dix", "onze", "douze", "treize", "quatorze", "quinze", "seize", "vingt", "trente",
        "quarante", "cinquante", "soixante", "cent", "mille", "due", "tre", "quattro", "cinque", "sei", "sette", "otto", "nove", "dieci", "undici",
        "dodici", "venti", "trenta", "quaranta", "cinquanta", "cento", "dos", "tres", "cuatro", "cinco", "seis", "siete", "ocho", "nueve", "diez", "once",
        "doce", "veinte", "treinta", "cuarenta", "cincuenta", "cien", "mil",
    ]

    /// Verneinungen, die je nach Satzzeichen davor oder danach etwas anderes verneinen.
    static let scoped: Set<String> = [
        "nicht", "nie", "kein", "keine", "keinen", "keinem", "keiner", "not", "never", "pas", "jamais", "nunca", "mai",
    ]

    static let negations: Set<String> = [
        "nicht", "nichts", "nie", "niemals", "niemand", "kein", "keine", "keinen", "keinem", "keiner", "keines", "nein", "ohne", "weder", "kaum",
        "not", "no", "never", "none", "nobody", "nothing", "without", "neither", "nor", "cannot", "don't", "doesn't", "didn't", "won't", "can't", "isn't", "aren't",
        "wasn't", "weren't", "shouldn't", "wouldn't", "couldn't", "haven't", "hasn't", "hadn't", "ne", "pas", "jamais", "rien", "aucun", "aucune", "sans", "personne",
        "non", "mai", "niente", "nessuno", "nessuna", "senza", "nunca", "nada", "nadie", "sin", "ningun", "ninguna", "tampoco",
    ]
}
