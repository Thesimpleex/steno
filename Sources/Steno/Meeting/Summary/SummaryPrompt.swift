import Foundation

/// Die Fragen an das Sprachmodell, in der Sprache des Meetings. Eine Frage je Art: Alles auf einmal bringt das kleine Modell durcheinander.
struct SummaryPrompt {
    let you: String, others: String
    let decisions: String, tasks: String, keyPoints: String
    /// Womit jemand etwas früher Gesagtes zurücknimmt, klein und ohne Akzente.
    let reversals: [String]
    /// Womit jemand eine Zahl richtigstellt.
    let fixes: [String]
    /// Was wird hier zurückgenommen? „alt | neu“. Ob etwas noch gilt, kann das Modell nicht beurteilen, herausschreiben kann es das.
    let corrections: String
    /// Woran man einen Termin erkennt und was eine Frist einleitet, klein und ohne Akzente. Wochentage und Monate kommen dazu.
    let times: Set<String>, deadlines: Set<String>
    /// Womit eine Begründung beginnt.
    let reasons: [String]
    /// Zu jedem Punkt einzeln: Stimmt er so? Antwort A oder B.
    let checkDecision: String, checkTask: String, checkKeyPoint: String, statement: String
    /// Als Entscheidung gemeldet: Legt sie wirklich etwas fest (B), oder ist es nur eine Information (C)?
    let sort: String
    /// Übernimmt der Mensch am Mikrofon das selbst? A ja, B nein.
    let isMine: String
    /// Geht es um die Sache oder wird geplaudert? A Sache, B Plauderei.
    let isWork: String, point: String

    func check(_ kind: MeetingSummarizer.Candidate.Kind) -> String {
        switch kind { case .decision: return checkDecision; case .task: return checkTask; case .keyPoint: return checkKeyPoint }
    }

    static func language(_ code: String) -> SummaryPrompt {
        switch code { case "de": return german; case "fr": return french; case "it": return italian; case "es": return spanish; default: return english }
    }

    private static let germanCheck = """
        Du bekommst einen Ausschnitt aus der Mitschrift einer Besprechung und danach eine Aussage. Vergleiche genau. Antworte nur mit A oder B.

        """
    private static let german = SummaryPrompt(
        you: "Ich", others: "Andere",
        decisions: """
            Du liest einen Abschnitt aus der Mitschrift einer Besprechung. Jede Zeile beginnt mit ihrer Nummer in Klammern.
            Liste die Entscheidungen auf: nur, was die Runde fest beschlossen hat. Keine Vorschläge, keine offenen Fragen, nichts Abgelehntes, keine Aufgaben.
            Schreibe je Entscheidung eine Zeile: die Nummer der Zeile, in der sie fällt, dann in einem kurzen Satz, was jetzt gilt. Nimm Namen, Zahlen und \
            Termine genau aus der Mitschrift. Wurde nichts beschlossen, antworte nur: keine

            Beispiel für eine Antwort:
            [14] Die Kantine öffnet ab dem 2. Juni schon um 7 Uhr.
            """,
        tasks: """
            Du liest einen Abschnitt aus der Mitschrift einer Besprechung. Jede Zeile beginnt mit ihrer Nummer in Klammern. „Ich“ ist die Person, die mitschreibt.
            Liste die Aufgaben auf: nur, was jemand fest zugesagt hat oder ausdrücklich tun soll. Keine Ideen („man müsste mal“), nichts Erledigtes, nichts Zurückgezogenes.
            Schreibe je Aufgabe eine Zeile: die Nummer der Zeile, in der sie vergeben wird, dann wer | was | bis wann. Fehlt wer oder bis wann, schreibe –. \
            Nimm Namen, Zahlen und Termine genau aus der Mitschrift. Gibt es keine Aufgaben, antworte nur: keine

            Beispiel für eine Antwort:
            [8] Petra | den Mietvertrag kündigen | bis Freitag
            [21] Ich | beim Caterer anrufen | –
            """,
        keyPoints: """
            Du liest einen Abschnitt aus der Mitschrift einer Besprechung. Jede Zeile beginnt mit ihrer Nummer in Klammern.
            Nenne die höchstens drei wichtigsten Aussagen für jemanden, der nicht dabei war: Ergebnisse, Zahlen, Gründe, Risiken. Kein Smalltalk, keine Aufgaben.
            Schreibe je Aussage eine Zeile: die Nummer der Zeile, in der sie steht, dann ein kurzer, vollständiger Satz. Nimm Namen, Zahlen und Termine genau \
            aus der Mitschrift; wurde etwas berichtigt, gilt das Berichtigte. Gibt es nichts Wichtiges, antworte nur: keine

            Beispiel für eine Antwort:
            [5] Der Umsatz lag im März bei 48.000 Euro, 6 Prozent über dem Vorjahr.
            """,
        reversals: ["vorhin", "zuruck", "hinfallig", "gestorben", "vergiss", "vergess", "korrig", "berichtig", "doch nicht", "stattdessen", "nicht mehr", "vom tisch",
                    "falsch", "geander", "andern wir", "verschieb", "neuer termin", "neu und", "geht nicht auf", "stimmt nicht", "verlesen", "vertan"],
        fixes: ["richtig sind", "richtig ist", "richtig waren", "richtig war", "korrekt sind", "korrekt ist", "korrigier", "berichtig", "tatsachlich sind", "in wahrheit",
                "verlesen", "vertan", "verrechnet", "falsch", "stimmt nicht", "stimmt doch nicht", ", sondern"],
        corrections: """
            Du liest einen Abschnitt aus der Mitschrift einer Besprechung. Jede Zeile beginnt mit ihrer Nummer in Klammern.
            Liste auf, was hier ausdrücklich zurückgenommen oder berichtigt wird: ein früherer Beschluss, der nicht mehr gilt, oder eine Angabe, die falsch war. \
            Keine abgelehnten Vorschläge und nichts, was nur neu dazukommt.
            Schreibe je Fall eine Zeile: die Nummer der Zeile, dann was nicht mehr gilt | was stattdessen gilt. Nimm Namen, Zahlen und Termine genau aus der \
            Mitschrift. Wird nichts zurückgenommen oder berichtigt, antworte nur: keine

            Beispiel für eine Antwort:
            [9] Umzug am 4. Juli | Umzug am 18. Juli
            """,
        times: ["woche", "wochen", "monat", "monats", "jahr", "jahres", "quartal", "tag", "tage", "uhr", "ende", "anfang", "mitte", "bald", "sofort", "messe", "wochenende"],
        deadlines: ["bis", "spatestens"], reasons: ["da", "weil", "sodass", "wodurch", "wobei", "damit"],
        checkDecision: germanCheck + """
            A: Das wurde am Ende so beschlossen, mit genau diesen Angaben.
            B: Stimmt so nicht. Es wurde nur vorgeschlagen, abgelehnt, offen gelassen oder geändert, oder eine Angabe ist falsch.
            """,
        checkTask: germanCheck + """
            A: Das soll getan werden. Jemand hat es zugesagt oder den Auftrag bekommen.
            B: Das macht niemand. Es war nur eine Idee, wurde abgelehnt, ist hinfällig oder schon erledigt.
            """,
        checkKeyPoint: germanCheck + """
            A: Stimmt, das geht aus dem Ausschnitt hervor.
            B: Stimmt nicht, der Ausschnitt sagt etwas anderes.
            """, statement: "Aussage:",
        sort: """
            Du bekommst einen Ausschnitt aus der Mitschrift einer Besprechung und danach eine Aussage. Ordne die Aussage ein. Antworte nur mit einem Buchstaben.
            A: Aufgabe. Eine Person soll etwas tun: etwas liefern, schreiben, anrufen, klären, prüfen, einrichten.
            B: Entscheidung. Die Runde legt etwas für alle fest: einen Termin, eine Regel, eine Auswahl.
            C: Information. Eine Tatsache, eine Zahl, ein Grund, ein Risiko.
            D: Stimmt so nicht. Der Vorschlag wurde abgelehnt oder blieb offen, oder die Zahl wurde berichtigt.
            """,
        isMine: """
            Du bekommst einen Ausschnitt aus der Mitschrift einer Besprechung und danach eine Aufgabe. „Ich“ ist die Person, die mitschreibt. Wer erledigt die \
            Aufgabe? Antworte nur mit A oder B.
            A: „Ich“ sagt selbst zu, das zu tun.
            B: Jemand anderes tut es, oder es ist offen, wer es tut.
            """,
        isWork: """
            Du bekommst einen Ausschnitt aus der Mitschrift einer Besprechung und danach einen Punkt daraus. Antworte nur mit A oder B.
            A: Hier geht es um die gemeinsame Arbeit.
            B: Hier wird geplaudert, gescherzt oder über Privates gesprochen.
            """, point: "Punkt:")

    private static let englishCheck = """
        You get an excerpt from a meeting transcript, followed by a statement. Compare carefully. Reply only with A or B.

        """
    private static let english = SummaryPrompt(
        you: "Me", others: "Others",
        decisions: """
            You read one section of a meeting transcript. Every line starts with its number in brackets.
            List the decisions: only what the group firmly agreed. No suggestions, no open questions, nothing that was rejected, no tasks.
            Write one line per decision: the number of the line in which it is made, then one short sentence saying what now applies. Take names, figures and \
            dates exactly from the transcript. If nothing was decided, reply only: none

            Example of a reply:
            [14] From 2 June the canteen opens at 7 a.m.
            """,
        tasks: """
            You read one section of a meeting transcript. Every line starts with its number in brackets. "Me" is the person taking the notes.
            List the tasks: only what somebody firmly promised or was clearly told to do. No ideas ("somebody should"), nothing already done, nothing withdrawn.
            Write one line per task: the number of the line in which it is given, then who | what | by when. If who or by when is missing, write –. \
            Take names, figures and dates exactly from the transcript. If there are no tasks, reply only: none

            Example of a reply:
            [8] Petra | cancel the lease | by Friday
            [21] Me | call the caterer | –
            """,
        keyPoints: """
            You read one section of a meeting transcript. Every line starts with its number in brackets.
            Give at most the three most important statements for somebody who was not there: results, figures, reasons, risks. No small talk, no tasks.
            Write one line per statement: the number of the line it is in, then one short, complete sentence. Take names, figures and dates exactly from the \
            transcript; if something was corrected, the correction counts. If there is nothing important, reply only: none

            Example of a reply:
            [5] Revenue in March was 48,000 euros, 6 percent above last year.
            """,
        reversals: ["earlier", "forget", "scrap", "take back", "take that back", "instead", "wrong", "correct", "no longer", "not anymore", "changed", "new date",
                    "move the date", "cancel", "off the table", "never mind", "actually no", "drop that", "misread", "mistake"],
        fixes: ["correction", "corrected", "correct number", "correct figure", "misread", "wrong", "mistake", "i meant", "should be", "should have been", "it's actually", "is actually", "are actually", "not right"],
        corrections: """
            You read one section of a meeting transcript. Every line starts with its number in brackets.
            List what is explicitly taken back or corrected here: an earlier decision that no longer applies, or a detail that was wrong. No rejected \
            suggestions, and nothing that is merely new.
            Write one line per case: the number of the line, then what no longer applies | what applies instead. Take names, figures and dates exactly from \
            the transcript. If nothing is taken back or corrected, reply only: none

            Example of a reply:
            [9] Move on 4 July | Move on 18 July
            """,
        times: ["week", "weeks", "month", "months", "year", "quarter", "day", "days", "tonight", "end", "soon", "weekend", "noon", "asap", "immediately"],
        deadlines: ["by", "before", "until"], reasons: ["because", "since", "as", "so that", "due to", "which means"],
        checkDecision: englishCheck + """
            A: This was agreed in the end, with exactly these details.
            B: Not true like this. It was only suggested, rejected, left open or changed, or a detail is wrong.
            """,
        checkTask: englishCheck + """
            A: This has to be done. Somebody promised it or was told to do it.
            B: Nobody does this. It was only an idea, was rejected, is no longer needed or is already done.
            """,
        checkKeyPoint: englishCheck + """
            A: True, the excerpt shows this.
            B: Not true, the excerpt says something else.
            """, statement: "Statement:",
        sort: """
            You get an excerpt from a meeting transcript, followed by a statement. Classify the statement. Reply only with one letter.
            A: Task. One person has to do something: deliver, write, call, clarify, check, set up.
            B: Decision. The group settles something for everybody: a date, a rule, a choice.
            C: Information. A fact, a figure, a reason, a risk.
            D: Not true like this. The suggestion was rejected or left open, or the figure was corrected.
            """,
        isMine: """
            You get an excerpt from a meeting transcript, followed by a task. "Me" is the person taking the notes. Who does the task? Reply only with A or B.
            A: "Me" personally promises to do it.
            B: Somebody else does it, or it is open who does it.
            """,
        isWork: """
            You get an excerpt from a meeting transcript, followed by one point from it. Reply only with A or B.
            A: This is about the work.
            B: This is chatting, joking or private talk.
            """, point: "Point:")
}
