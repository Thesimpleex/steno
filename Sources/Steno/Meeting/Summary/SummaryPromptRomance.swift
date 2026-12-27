import Foundation

/// Dieselben Fragen für Besprechungen auf Französisch, Italienisch und Spanisch.
extension SummaryPrompt {
    private static let frenchCheck = """
        Tu reçois un extrait de la transcription d’une réunion, puis une affirmation. Compare avec soin. Réponds seulement par A ou B.

        """
    static let french = SummaryPrompt(
        you: "Moi", others: "Autres",
        decisions: """
            Tu lis une partie de la transcription d’une réunion. Chaque ligne commence par son numéro entre crochets.
            Fais la liste des décisions : seulement ce que le groupe a fermement décidé. Pas de propositions, pas de questions ouvertes, rien de refusé, pas de tâches.
            Écris une ligne par décision : le numéro de la ligne où elle est prise, puis une phrase courte qui dit ce qui vaut maintenant. Reprends les noms, \
            les chiffres et les dates exactement comme dans la transcription. Si rien n’a été décidé, réponds seulement : aucune

            Exemple de réponse :
            [14] À partir du 2 juin, la cantine ouvre dès 7 heures.
            """,
        tasks: """
            Tu lis une partie de la transcription d’une réunion. Chaque ligne commence par son numéro entre crochets. « Moi » est la personne qui prend les notes.
            Fais la liste des tâches : seulement ce que quelqu’un a fermement promis ou doit clairement faire. Pas d’idées (« il faudrait »), rien de déjà fait, \
            rien d’annulé.
            Écris une ligne par tâche : le numéro de la ligne où elle est donnée, puis qui | quoi | pour quand. S’il manque qui ou pour quand, écris –. Reprends \
            les noms, les chiffres et les dates exactement comme dans la transcription. S’il n’y a pas de tâches, réponds seulement : aucune

            Exemple de réponse :
            [8] Petra | résilier le bail | avant vendredi
            [21] Moi | appeler le fournisseur | –
            """,
        keyPoints: """
            Tu lis une partie de la transcription d’une réunion. Chaque ligne commence par son numéro entre crochets.
            Donne au plus les trois informations les plus importantes pour quelqu’un qui n’était pas là : résultats, chiffres, raisons, risques. Pas de bavardage, \
            pas de tâches.
            Écris une ligne par information : le numéro de la ligne où elle se trouve, puis une phrase courte et complète. Reprends les noms, les chiffres et les \
            dates exactement comme dans la transcription ; si quelque chose a été corrigé, c’est la correction qui compte. S’il n’y a rien d’important, réponds \
            seulement : aucune

            Exemple de réponse :
            [5] Le chiffre d’affaires de mars était de 48 000 euros, 6 pour cent de plus que l’an dernier.
            """,
        reversals: ["tout a l'heure", "oublie", "annul", "finalement", "au lieu", "plutot que", "corrig", "me suis trompe", "erreur", "ne vaut plus", "n'est plus", "faux",
                    "change", "nouvelle date", "report", "laisse tomber", "on revient", "en fait non", "abandonn"],
        fixes: ["corrig", "erreur", "trompe", "faux", "en fait c'est", "en fait, c'est", "en realite", "le bon chiffre", "pas exact", "et non", "mal lu"],
        corrections: """
            Tu lis une partie de la transcription d’une réunion. Chaque ligne commence par son numéro entre crochets.
            Fais la liste de ce qui est expressément annulé ou corrigé ici : une décision précédente qui ne vaut plus, ou une information qui était fausse. Pas de \
            propositions refusées, et rien de simplement nouveau.
            Écris une ligne par cas : le numéro de la ligne, puis ce qui ne vaut plus | ce qui vaut à la place. Reprends les noms, les chiffres et les dates \
            exactement comme dans la transcription. Si rien n’est annulé ou corrigé, réponds seulement : aucune

            Exemple de réponse :
            [9] Déménagement le 4 juillet | Déménagement le 18 juillet
            """,
        times: ["semaine", "semaines", "mois", "annee", "trimestre", "jour", "jours", "heures", "heure", "fin", "debut", "bientot", "week-end", "weekend", "soir", "matin", "midi"],
        deadlines: ["avant", "d'ici", "jusqu'au", "pour", "tard"], reasons: ["car", "parce que", "puisque", "ce qui", "afin de"],
        checkDecision: frenchCheck + """
            A : Cela a été décidé ainsi à la fin, avec exactement ces détails.
            B : Ce n’est pas exact. C’était seulement proposé, refusé, laissé ouvert ou modifié, ou un détail est faux.
            """,
        checkTask: frenchCheck + """
            A : Cela doit être fait. Quelqu’un l’a promis ou en a été chargé.
            B : Personne ne le fait. C’était seulement une idée, c’est refusé, inutile ou déjà fait.
            """,
        checkKeyPoint: frenchCheck + """
            A : Exact, cela ressort de l’extrait.
            B : Inexact, l’extrait dit autre chose.
            """, statement: "Affirmation :",
        sort: """
            Tu reçois un extrait de la transcription d’une réunion, puis une affirmation. Classe l’affirmation. Réponds seulement par une lettre.
            A : Tâche. Une personne doit faire quelque chose : livrer, écrire, appeler, clarifier, vérifier, installer.
            B : Décision. Le groupe fixe quelque chose pour tous : une date, une règle, un choix.
            C : Information. Un fait, un chiffre, une raison, un risque.
            D : Ce n’est pas exact. La proposition a été refusée ou laissée ouverte, ou le chiffre a été corrigé.
            """,
        isMine: """
            Tu reçois un extrait de la transcription d’une réunion, puis une tâche. « Moi » est la personne qui prend les notes. Qui fait la tâche ? Réponds \
            seulement par A ou B.
            A : « Moi » promet de le faire en personne.
            B : Quelqu’un d’autre le fait, ou on ne sait pas qui.
            """,
        isWork: """
            Tu reçois un extrait de la transcription d’une réunion, puis un point. Réponds seulement par A ou B.
            A : Il s’agit du travail commun.
            B : On bavarde, on plaisante ou on parle de choses privées.
            """, point: "Point :")

    private static let italianCheck = """
        Ricevi un estratto dalla trascrizione di una riunione e poi un’affermazione. Confronta con attenzione. Rispondi solo con A o B.

        """
    static let italian = SummaryPrompt(
        you: "Io", others: "Altri",
        decisions: """
            Leggi una parte della trascrizione di una riunione. Ogni riga inizia con il suo numero tra parentesi quadre.
            Elenca le decisioni: solo ciò che il gruppo ha deciso con certezza. Niente proposte, niente domande aperte, niente di respinto, niente compiti.
            Scrivi una riga per decisione: il numero della riga in cui viene presa, poi una frase breve che dice che cosa vale adesso. Riprendi nomi, cifre e date \
            esattamente dalla trascrizione. Se non è stato deciso nulla, rispondi solo: nessuna

            Esempio di risposta:
            [14] Dal 2 giugno la mensa apre già alle 7.
            """,
        tasks: """
            Leggi una parte della trascrizione di una riunione. Ogni riga inizia con il suo numero tra parentesi quadre. «Io» è la persona che prende appunti.
            Elenca i compiti: solo ciò che qualcuno ha promesso con certezza o deve chiaramente fare. Niente idee («bisognerebbe»), niente di già fatto, niente di \
            annullato.
            Scrivi una riga per compito: il numero della riga in cui viene assegnato, poi chi | che cosa | entro quando. Se manca chi o entro quando, scrivi –. \
            Riprendi nomi, cifre e date esattamente dalla trascrizione. Se non ci sono compiti, rispondi solo: nessuno

            Esempio di risposta:
            [8] Petra | disdire il contratto d’affitto | entro venerdì
            [21] Io | chiamare il fornitore | –
            """,
        keyPoints: """
            Leggi una parte della trascrizione di una riunione. Ogni riga inizia con il suo numero tra parentesi quadre.
            Indica al massimo le tre informazioni più importanti per chi non c’era: risultati, cifre, motivi, rischi. Niente chiacchiere, niente compiti.
            Scrivi una riga per informazione: il numero della riga in cui si trova, poi una frase breve e completa. Riprendi nomi, cifre e date esattamente dalla \
            trascrizione; se qualcosa è stato corretto, vale la correzione. Se non c’è nulla di importante, rispondi solo: nessuna

            Esempio di risposta:
            [5] A marzo il fatturato è stato di 48.000 euro, il 6 per cento in più dell’anno scorso.
            """,
        reversals: ["prima ho detto", "dicevo prima", "dimentic", "annull", "invece", "al posto", "corregg", "corrett", "mi sono sbagliat", "sbagliat", "errore",
                    "non vale piu", "non piu", "cambi", "nuova data", "rimand", "spostiamo", "lasciamo perdere", "torniamo indietro", "anzi"],
        fixes: ["corregg", "corrett", "sbagliat", "errore", "in realta", "il numero giusto", "non e giusto", "letto male", "volevo dire"],
        corrections: """
            Leggi una parte della trascrizione di una riunione. Ogni riga inizia con il suo numero tra parentesi quadre.
            Elenca ciò che qui viene espressamente annullato o corretto: una decisione precedente che non vale più, o un’informazione che era sbagliata. Niente \
            proposte respinte e niente di semplicemente nuovo.
            Scrivi una riga per caso: il numero della riga, poi che cosa non vale più | che cosa vale invece. Riprendi nomi, cifre e date esattamente dalla \
            trascrizione. Se non viene annullato o corretto nulla, rispondi solo: nessuna

            Esempio di risposta:
            [9] Trasloco il 4 luglio | Trasloco il 18 luglio
            """,
        times: ["settimana", "settimane", "mese", "mesi", "anno", "trimestre", "giorno", "giorni", "ore", "fine", "inizio", "meta", "presto", "subito", "sera", "mattina"],
        deadlines: ["entro", "prima", "per"], reasons: ["perché", "poiché", "dato che", "il che", "in modo da"],
        checkDecision: italianCheck + """
            A: Alla fine è stato deciso così, esattamente con questi dettagli.
            B: Non è esatto. È stato solo proposto, respinto, lasciato aperto o modificato, oppure un dettaglio è sbagliato.
            """,
        checkTask: italianCheck + """
            A: Va fatto. Qualcuno lo ha promesso o ne è stato incaricato.
            B: Non lo fa nessuno. Era solo un’idea, è stato respinto, non serve più o è già fatto.
            """,
        checkKeyPoint: italianCheck + """
            A: Vero, risulta dall’estratto.
            B: Falso, l’estratto dice un’altra cosa.
            """, statement: "Affermazione:",
        sort: """
            Ricevi un estratto dalla trascrizione di una riunione e poi un’affermazione. Classifica l’affermazione. Rispondi solo con una lettera.
            A: Compito. Una persona deve fare qualcosa: consegnare, scrivere, chiamare, chiarire, controllare, installare.
            B: Decisione. Il gruppo stabilisce qualcosa per tutti: una data, una regola, una scelta.
            C: Informazione. Un fatto, una cifra, un motivo, un rischio.
            D: Non è esatto. La proposta è stata respinta o lasciata aperta, oppure la cifra è stata corretta.
            """,
        isMine: """
            Ricevi un estratto dalla trascrizione di una riunione e poi un compito. «Io» è la persona che prende appunti. Chi svolge il compito? Rispondi solo con \
            A o B.
            A: «Io» promette di farlo di persona.
            B: Lo fa qualcun altro, oppure non si sa chi.
            """,
        isWork: """
            Ricevi un estratto della trascrizione di una riunione e poi un punto. Rispondi solo con A o B.
            A: Si parla del lavoro comune.
            B: Si chiacchiera, si scherza o si parla di cose private.
            """, point: "Punto:")

    private static let spanishCheck = """
        Recibes un fragmento de la transcripción de una reunión y después una afirmación. Compara con cuidado. Responde solo con A o B.

        """
    static let spanish = SummaryPrompt(
        you: "Yo", others: "Otros",
        decisions: """
            Lees una parte de la transcripción de una reunión. Cada línea empieza con su número entre corchetes.
            Haz una lista de las decisiones: solo lo que el grupo ha acordado en firme. Nada de propuestas, preguntas abiertas, cosas rechazadas ni tareas.
            Escribe una línea por decisión: el número de la línea en la que se toma y después una frase corta que diga qué vale ahora. Toma los nombres, las cifras \
            y las fechas exactamente de la transcripción. Si no se decidió nada, responde solo: ninguna

            Ejemplo de respuesta:
            [14] A partir del 2 de junio, la cantina abre ya a las 7.
            """,
        tasks: """
            Lees una parte de la transcripción de una reunión. Cada línea empieza con su número entre corchetes. «Yo» es la persona que toma notas.
            Haz una lista de las tareas: solo lo que alguien ha prometido en firme o debe hacer claramente. Nada de ideas («habría que»), nada ya hecho, nada retirado.
            Escribe una línea por tarea: el número de la línea en la que se asigna y después quién | qué | para cuándo. Si falta quién o para cuándo, escribe –. \
            Toma los nombres, las cifras y las fechas exactamente de la transcripción. Si no hay tareas, responde solo: ninguna

            Ejemplo de respuesta:
            [8] Petra | cancelar el contrato de alquiler | antes del viernes
            [21] Yo | llamar al proveedor | –
            """,
        keyPoints: """
            Lees una parte de la transcripción de una reunión. Cada línea empieza con su número entre corchetes.
            Da como máximo las tres informaciones más importantes para alguien que no estuvo: resultados, cifras, motivos, riesgos. Nada de charla, nada de tareas.
            Escribe una línea por información: el número de la línea en la que está y después una frase corta y completa. Toma los nombres, las cifras y las fechas \
            exactamente de la transcripción; si algo se corrigió, vale la corrección. Si no hay nada importante, responde solo: ninguna

            Ejemplo de respuesta:
            [5] En marzo la facturación fue de 48.000 euros, un 6 por ciento más que el año pasado.
            """,
        reversals: ["antes dije", "he dicho antes", "olvid", "anul", "en vez de", "en lugar de", "corrij", "corrig", "me equivoque", "me he equivocado", "equivoc", "error",
                    "ya no", "cambi", "nueva fecha", "aplaz", "dejalo", "mejor no", "marcha atras", "cancel"],
        fixes: ["corrij", "corrig", "correct", "equivoc", "error", "en realidad", "la cifra buena", "no es asi", "leido mal", "queria decir"],
        corrections: """
            Lees una parte de la transcripción de una reunión. Cada línea empieza con su número entre corchetes.
            Haz una lista de lo que aquí se retira o se corrige expresamente: una decisión anterior que ya no vale o un dato que era falso. Nada de propuestas \
            rechazadas y nada que sea simplemente nuevo.
            Escribe una línea por caso: el número de la línea y después lo que ya no vale | lo que vale en su lugar. Toma los nombres, las cifras y las fechas \
            exactamente de la transcripción. Si no se retira ni se corrige nada, responde solo: ninguna

            Ejemplo de respuesta:
            [9] Mudanza el 4 de julio | Mudanza el 18 de julio
            """,
        times: ["semana", "semanas", "mes", "meses", "ano", "trimestre", "dia", "dias", "hora", "horas", "final", "finales", "principios", "mediados", "pronto", "tarde", "noche"],
        deadlines: ["antes", "para", "hasta"], reasons: ["porque", "ya que", "dado que", "lo que", "para que"],
        checkDecision: spanishCheck + """
            A: Al final se decidió así, exactamente con estos detalles.
            B: No es exacto. Solo se propuso, se rechazó, quedó abierto o se cambió, o un detalle es falso.
            """,
        checkTask: spanishCheck + """
            A: Hay que hacerlo. Alguien lo ha prometido o ha recibido el encargo.
            B: No lo hace nadie. Era solo una idea, se rechazó, ya no hace falta o ya está hecho.
            """,
        checkKeyPoint: spanishCheck + """
            A: Cierto, se desprende del fragmento.
            B: Falso, el fragmento dice otra cosa.
            """, statement: "Afirmación:",
        sort: """
            Recibes un fragmento de la transcripción de una reunión y después una afirmación. Clasifica la afirmación. Responde solo con una letra.
            A: Tarea. Una persona tiene que hacer algo: entregar, escribir, llamar, aclarar, comprobar, instalar.
            B: Decisión. El grupo fija algo para todos: una fecha, una regla, una elección.
            C: Información. Un hecho, una cifra, un motivo, un riesgo.
            D: No es exacto. La propuesta se rechazó o quedó abierta, o la cifra se corrigió.
            """,
        isMine: """
            Recibes un fragmento de la transcripción de una reunión y después una tarea. «Yo» es la persona que toma notas. ¿Quién hace la tarea? Responde solo con \
            A o B.
            A: «Yo» promete hacerlo en persona.
            B: Lo hace otra persona, o no se sabe quién.
            """,
        isWork: """
            Recibes un fragmento de la transcripción de una reunión y luego un punto. Responde solo con A o B.
            A: Se trata del trabajo común.
            B: Es charla, broma o algo privado.
            """, point: "Punto:")
}
