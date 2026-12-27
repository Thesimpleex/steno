import Foundation

/// Zwei gezielte Nachfragen, die dem Modell leichter fallen als ein ganzer Abschnitt: Was sagt jemand mit „ich ruf da morgen an“ zu,
/// und wird ein Beschluss später noch geändert?
struct SummaryFollowUp {
    /// Woran man eine Zusage erkennt: klein und ohne Akzente, als regulärer Ausdruck je Satz. `past` schließt Erzähltes aus.
    let pronoun: String, verbs: String, past: String
    /// Was verspricht die Person? „was | bis wann“
    let promise: String, remark: String
    /// Was gilt jetzt? „[Zeile] Satz“ – ob das Alte damit überholt ist, entscheidet eine Regel, das Modell kann es nicht beurteilen.
    let later: String, agreed: String
    /// Womit das Modell sagt, dass etwas ganz ausfällt, klein und ohne Akzente.
    let cancelled: [String]

    func soundsLikePromise(_ text: String) -> Bool {
        text.matches(of: #/[^.!?;]+[.!?;]*/#).contains { sentence in
            // „Wann schließt du die Fahnen ab, Giorgio?“ sagt nichts zu.
            guard !sentence.output.contains("?") else { return false }
            let said = TextCleanup.fold(String(sentence.output)).replacingOccurrences(of: "’", with: "'")
            func has(_ pattern: String) -> Bool { said.range(of: pattern, options: .regularExpression) != nil }
            return has(pronoun) && has(verbs) && !(past != "" && has(past))
        }
    }

    static func language(_ code: String) -> SummaryFollowUp {
        switch code { case "de": return german; case "fr": return french; case "it": return italian; case "es": return spanish; default: return english }
    }

    private static let german = SummaryFollowUp(
        pronoun: #"\bich\b"#,
        verbs: #"\b(mach|ruf|frag|schick|schreib|kummer|klar|bring|hol|bestell|besorg|leg|red|sprech|geb|gib|pruf|stell|trag|sag|meld|organisier|erledig|ubernehm|bereit|bau|kauf|druck|lass|zeig|such|rechn|buch|reservier|vereinbar|teil|verschick|les|geh|fahr|setz|bin|hab|krieg|reich|liefer)e?\b"#,
        past: #"\b(hab|habe) ich .*(ge\w+t|ge\w+en)\b|\bich (hab|habe|hatte|war|wollte|wurde|konnte|musste) "#,
        promise: """
            Du bekommst einen Ausschnitt aus der Mitschrift einer Besprechung und danach einen Beitrag daraus.
            Was verspricht die Person in diesem Beitrag, nach der Besprechung zu erledigen? Antworte mit nur einer Zeile: was sie tut | bis wann. Nenne die \
            Sache beim Namen, auch wenn sie nur „das“ sagt. Fehlt bis wann, schreibe –. Nimm Namen, Zahlen und Termine genau aus der Mitschrift.
            Verspricht sie nichts, erzählt, scherzt, fragt oder überlegt sie nur, oder ist es schon erledigt, antworte nur: nichts

            Beispiel für eine Antwort:
            beim Caterer anrufen | bis Freitag
            """, remark: "Beitrag:",
        later: """
            Du bekommst einen späteren Ausschnitt aus einer Besprechung und danach etwas, das früher vereinbart wurde. Jede Zeile beginnt mit ihrer Nummer in Klammern.
            Wird das in dem Ausschnitt geändert, verschoben, ersetzt oder abgesagt? Dann schreibe eine Zeile: die Nummer der Zeile, in der die Änderung steht, \
            und in einem kurzen Satz, was jetzt gilt. Sonst schreibe nur: bleibt
            """, agreed: "Früher vereinbart:",
        cancelled: ["abgesagt", "entfallt", "fallt aus", "fallt weg", "zuruckgenommen", "gestrichen", "hinfallig", "gestorben", "vom tisch"])

    private static let english = SummaryFollowUp(
        pronoun: #"\b(i'll|i will|i'm going to|i am going to|i can do|let me|leave (it|that) (with|to) me)\b"#, verbs: "", past: "i'll be honest|i'll never|i'll admit",
        promise: """
            You get an excerpt from a meeting transcript, followed by one remark from it.
            What does the person promise in this remark to do after the meeting? Reply with one line only: what they do | by when. Name the thing itself, even \
            if they only say "that". If by when is missing, write –. Take names, figures and dates exactly from the transcript.
            If they promise nothing, only tell a story, joke, ask or think aloud, or if it is already done, reply only: nothing

            Example of a reply:
            call the caterer | by Friday
            """, remark: "Remark:",
        later: """
            You get a later excerpt from a meeting, followed by something that was agreed earlier. Every line starts with its number in brackets.
            Is it changed, moved, replaced or called off in this excerpt? Then write one line: the number of the line with the change, and in a short sentence \
            what applies now. Otherwise write only: stays
            """, agreed: "Agreed earlier:",
        cancelled: ["called off", "cancelled", "canceled", "dropped", "withdrawn", "off the table"])

    private static let french = SummaryFollowUp(
        pronoun: #"\b(je|j'|moi)"#,
        verbs: #"\b(vais|occupe|appelle|rappelle|envoie|demande|fais|prends|prepare|ecris|regarde|passe|apporte|reserve|commande|charge|mets|verifie|imprime|\w+erai|\w+rai)\b"#,
        past: #"\bje ne\b|j'ai \w+e\b"#,
        promise: """
            Tu reçois un extrait de la transcription d'une réunion, suivi d'un propos tiré de cet extrait.
            Que promet la personne dans ce propos de faire après la réunion ? Réponds par une seule ligne : ce qu'elle fait | pour quand. Nomme la chose, même \
            si elle dit seulement « ça ». S'il manque pour quand, écris –. Reprends les noms, chiffres et dates exactement de la transcription.
            Si elle ne promet rien, raconte, plaisante, pose une question ou réfléchit seulement, ou si c'est déjà fait, réponds seulement : rien

            Exemple de réponse :
            appeler le traiteur | avant vendredi
            """, remark: "Propos :",
        later: """
            Tu reçois un extrait plus tardif d'une réunion, suivi de quelque chose qui a été convenu plus tôt. Chaque ligne commence par son numéro entre crochets.
            Est-ce changé, déplacé, remplacé ou annulé dans cet extrait ? Alors écris une ligne : le numéro de la ligne où se trouve le changement et, en une \
            phrase courte, ce qui vaut maintenant. Sinon, écris seulement : inchangé
            """, agreed: "Convenu plus tôt :",
        cancelled: ["annule", "abandonne", "supprime", "n'a plus lieu", "retire"])

    private static let italian = SummaryFollowUp(
        pronoun: "",
        verbs: #"\b(ci penso io|lo faccio io|me ne occupo|chiamo|mando|scrivo|chiedo|porto|preparo|prenoto|ordino|sento io|faccio io|\w+ero|\w+iro|\w+aro|vado|passo io)\b"#, past: "",
        promise: """
            Ricevi un estratto della trascrizione di una riunione e poi un intervento tratto da esso.
            Che cosa promette la persona in questo intervento di fare dopo la riunione? Rispondi con una sola riga: che cosa fa | entro quando. Nomina la cosa, \
            anche se dice solo «questo». Se manca entro quando, scrivi –. Prendi nomi, cifre e date esattamente dalla trascrizione.
            Se non promette niente, racconta, scherza, chiede o riflette soltanto, o se è già fatto, rispondi solo: niente

            Esempio di risposta:
            chiamare il catering | entro venerdì
            """, remark: "Intervento:",
        later: """
            Ricevi un estratto successivo di una riunione e poi qualcosa che era stato concordato prima. Ogni riga comincia con il suo numero tra parentesi.
            In questo estratto viene cambiato, spostato, sostituito o annullato? Allora scrivi una riga: il numero della riga in cui si trova il cambiamento e, \
            in una frase breve, che cosa vale adesso. Altrimenti scrivi solo: resta
            """, agreed: "Concordato prima:",
        cancelled: ["annullat", "saltat", "ritirat", "cancellat"])

    private static let spanish = SummaryFollowUp(
        pronoun: "",
        verbs: #"\b(me encargo|llamo|mando|escribo|pregunto|pido|traigo|preparo|reservo|lo hago|hago yo|voy a|\w+are|\w+ere|\w+ire|paso yo|yo)\b"#, past: "",
        promise: """
            Recibes un fragmento de la transcripción de una reunión y después una intervención de él.
            ¿Qué promete la persona en esta intervención hacer después de la reunión? Responde con una sola línea: qué hace | para cuándo. Nombra la cosa, \
            aunque solo diga «eso». Si falta para cuándo, escribe –. Toma nombres, cifras y fechas exactamente de la transcripción.
            Si no promete nada, solo cuenta algo, bromea, pregunta o piensa en voz alta, o si ya está hecho, responde solo: nada

            Ejemplo de respuesta:
            llamar al catering | antes del viernes
            """, remark: "Intervención:",
        later: """
            Recibes un fragmento posterior de una reunión y después algo que se acordó antes. Cada línea empieza con su número entre corchetes.
            ¿Se cambia, se aplaza, se sustituye o se cancela en este fragmento? Entonces escribe una línea: el número de la línea en la que está el cambio y, en \
            una frase corta, qué vale ahora. Si no, escribe solo: sigue igual
            """, agreed: "Acordado antes:",
        cancelled: ["cancela", "anula", "retira"])
}
