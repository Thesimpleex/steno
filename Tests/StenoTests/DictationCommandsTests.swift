import XCTest
@testable import Steno

/// Die Beispiele mit „Whisper“ im Namen sind echte Ausgaben von Whisper Large v3 Turbo zu gesprochenen Befehlen.
final class DictationCommandsTests: XCTestCase {
    private func check(_ language: String, _ cases: [(String, String)], file: StaticString = #filePath, line: UInt = #line) {
        for (spoken, expected) in cases {
            XCTAssertEqual(DictationCommands.apply(spoken, language: language), expected, "[\(language)] \(spoken)", file: file, line: line)
            XCTAssertEqual(DictationCommands.apply(spoken, language: "auto"), expected, "[auto] \(spoken)", file: file, line: line)
        }
    }

    private func checkUntouched(_ language: String, _ texts: [String], file: StaticString = #filePath, line: UInt = #line) {
        check(language, texts.map { ($0, $0) }, file: file, line: line)
        // Auch mitten in einem längeren Text, und der Text davor bleibt dabei unberührt.
        for text in texts {
            let long = "Guten Tag zusammen. " + text + " Bis morgen."
            XCTAssertEqual(DictationCommands.apply(long, language: language), long, file: file, line: line)
            XCTAssertNil(DictationCommands.retraction(in: text, language: language), text, file: file, line: line)
        }
    }

    // MARK: Echte Whisper-Ausgaben

    func testWhisperGerman() {
        check("de", [
            ("Hallo Peter, neue Zeile, danke für deine Nachricht.", "Hallo Peter,\ndanke für deine Nachricht."),
            ("Das ist der erste Satz, neuer Absatz, jetzt kommt der zweite.", "Das ist der erste Satz.\n\nJetzt kommt der zweite."),
            ("Das ist der erste Satz. Neuer Absatz. Jetzt kommt der zweite.", "Das ist der erste Satz.\n\nJetzt kommt der zweite."),
            ("Wir treffen uns um drei, streicht das. Wir treffen uns um vier.", "Wir treffen uns um vier."),
            ("Wir treffen uns um drei, streicht das, wir treffen uns um vier.", "Wir treffen uns um vier."),
            ("Der Entwurf ist gut. Ich schicke ihn morgen. Streich den letzten Satz. Ich schicke ihn heute.",
             "Der Entwurf ist gut. Ich schicke ihn heute."),
            ("Einkaufsliste, neuer Punkt, Milch, neuer Punkt, Eier, neuer Punkt, Brot.", "Einkaufsliste:\n- Milch\n- Eier\n- Brot"),
            ("Einkaufsliste neuer.milch, neuer.eier, neuer.brot.", "Einkaufsliste\n- Milch\n- Eier\n- Brot"),
        ])
    }

    func testWhisperEnglish() {
        check("en", [
            ("Hi Peter. New line. Thanks for your message.", "Hi Peter.\nThanks for your message."),
            ("Hi Peter, New Line, thanks for your message.", "Hi Peter,\nThanks for your message."),
            ("This is the first sentence, new paragraph, and here comes the second.", "This is the first sentence.\n\nAnd here comes the second."),
            ("We meet at 3. Scratch that. We meet at 4.", "We meet at 4."),
            ("The draft is good. I will send it tomorrow. Delete the last sentence. I will send it today.",
             "The draft is good. I will send it today."),
            ("Shopping list. Bullet point. Milk. Bullet point. Eggs. Bullet point. Bread.", "Shopping list.\n- Milk\n- Eggs\n- Bread"),
            ("Shopping list, bullet point, milk, bullet point, eggs, bullet point, bread.", "Shopping list:\n- Milk\n- Eggs\n- Bread"),
        ])
    }

    func testWhisperFrench() {
        check("fr", [
            ("Bonjour Pierre, nouvelle ligne, merci pour ton message.", "Bonjour Pierre,\nMerci pour ton message."),
            ("Voici la première phrase. Nouveau paragraphe. Voici la deuxième.", "Voici la première phrase.\n\nVoici la deuxième."),
            ("Voici la première phrase, nouveau paragraphe, et voici la deuxième.", "Voici la première phrase.\n\nEt voici la deuxième."),
            ("On se voit à 3h. Efface ça. On se voit à 4h.", "On se voit à 4h."),
            ("Le texte est bon. Je l'envoie demain. Supprime la dernière phrase. Je l'envoie aujourd'hui.",
             "Le texte est bon. Je l'envoie aujourd'hui."),
            ("Deux courses, nouveau point, du lait, nouveau point, des oeufs, nouveau point, du pain.",
             "Deux courses:\n- Du lait\n- Des oeufs\n- Du pain"),
            ("Liste de course. Nouveau point de lait. Nouveau point des œufs. Nouveau point de pain.",
             "Liste de course.\n- De lait\n- Des œufs\n- De pain"),
        ])
    }

    func testWhisperItalian() {
        check("it", [
            ("Ciao Pietro, nuova riga, grazie per il tuo messaggio.", "Ciao Pietro,\nGrazie per il tuo messaggio."),
            ("Questa è la prima frase, nuovo paragrafo, e adesso arriva la seconda.", "Questa è la prima frase.\n\nE adesso arriva la seconda."),
            ("Ci vediamo alle 3. Cancella questo. Ci vediamo alle 4.", "Ci vediamo alle 4."),
            ("Il testo va bene. Lo mando domani. Cancella l'ultima frase. Lo mando oggi.", "Il testo va bene. Lo mando oggi."),
            ("Lista della spesa, nuovo punto, latte, nuovo punto, uova, nuovo punto, pane.", "Lista della spesa:\n- Latte\n- Uova\n- Pane"),
            ("Lista della spesa nuovo.latte, nuovo.uova, nuovo.pane.", "Lista della spesa\n- Latte\n- Uova\n- Pane"),
        ])
    }

    func testWhisperSpanish() {
        check("es", [
            ("Hola Pedro, Nueva Línea, gracias por tu mensaje.", "Hola Pedro,\nGracias por tu mensaje."),
            ("Esta es la primera frase, nuevo párrafo, y ahora viene la segunda.", "Esta es la primera frase.\n\nY ahora viene la segunda."),
            ("Nos vemos a las tres. Borra eso. Nos vemos a las cuatro.", "Nos vemos a las cuatro."),
            ("El texto está bien. Lo mando mañana. Borra la última frase. Lo mando hoy.", "El texto está bien. Lo mando hoy."),
            ("Lista de la compra, nuevo punto, leche, nuevo punto, huevos, nuevo punto, pan.", "Lista de la compra:\n- Leche\n- Huevos\n- Pan"),
        ])
    }

    /// Ohne Pause gesprochen fehlen die Satzzeichen: Dann bleibt lieber alles stehen.
    func testWhisperWithoutPausesStaysText() {
        for text in ["Das ist der erste Satz neuer Absatz jetzt kommt der zweite.", "Hallo Peter Neuezeile Danke für deine Nachricht.",
                     "This is the first sentence new paragraph and here comes the second.", "Ciao Pietro Nuova Riga grazie per il tuo messaggio.",
                     "Questa è la prima frase, nuovo paragrafo e adesso arriva alla seconda.", "Hola Pedro Nueva Línea, gracias por tu mensaje.",
                     "Wir treffen uns um drei. Reicht das? Wir treffen uns um vier."] {
            XCTAssertEqual(DictationCommands.apply(text, language: "auto"), text)
        }
    }

    // MARK: Normale Sätze sind keine Befehle

    func testNormalGermanSentences() {
        checkUntouched("de", [
            "Wir brauchen eine neue Zeile in der Tabelle.",
            "Neue Zeile in der Tabelle einfügen.",
            "Füg bitte eine neue Zeile ein.",
            "Eine neue Zeile, bitte.",
            "In Paragraf 3 steht ein neuer Absatz.",
            "Neuer Absatz im Vertrag regelt die Haftung.",
            "Das ist ein neuer Absatz, der die Haftung regelt.",
            "Ein neuer Absatz, eine neue Zeile, ein neuer Titel.",
            "Änderungen sind neue Spalte, neue Zeile, neuer Titel.",
            "Neue Zeile, neue Spalte, fertig.",
            "Neue Spalte. Neue Zeile. Neuer Titel.",
            "Ich habe zwei Wünsche, neue Zeile und neue Spalte.",
            "Die Überschrift lautet: Neuer Absatz.",
            "Er sagte „Neue Zeile“ und meinte es ernst.",
            "Der Befehl heißt \"neuer Absatz\", nicht anders.",
            "Es gibt neuer Absatz, neue Zeile und streich das.",
            "Neuer Absatz?",
            "Ein neuer Punkt auf der Agenda ist das Budget.",
            "Neuer Punkt auf der Agenda ist das Budget.",
            "Neuer Punkt auf der Agenda ist das Budget. Neuer Punkt im Protokoll ist der Umzug.",
            "Nächster Punkt, das Budget.",
            "Der nächste Punkt ist wichtig.",
            "Das ist ein wichtiger Stichpunkt, den wir brauchen.",
            "Streich das aus dem Protokoll.",
            "Streich das bitte.",
            "Streich das, bitte.",
            "Streich das, was du nicht brauchst.",
            "Streich das, wenn es nicht passt.",
            "Streich das, und schick es mir dann.",
            "Bitte streich das.",
            "Peter, streich das.",
            "Wenn du das nicht brauchst, streich das.",
            "Der Satz ist viel zu lang, streich das.",
            "Du hast damit völlig recht, streich das.",
            "Kannst du das noch prüfen, streich das sonst.",
            "Er streicht das Zimmer.",
            "Er streicht das.",
            "Streicht das die Kosten?",
            "Kannst du bitte den letzten Satz streichen?",
            "Streich den letzten Satz in Kapitel 2.",
            "Bitte streich den letzten Satz.",
            "Er bat mich, streich den letzten Satz, wenn er stört.",
            "Der Tisch steht im neuen Absatzmarkt.",
            "Manuel Neuer punktet wieder.",
            "Der Kunde meinte gestern, streich das.",
            "Der Kunde meinte gestern, streich das. Ich habe es dann gemacht.",
            "Das ist mir viel zu teuer, streich das, das brauchen wir nicht.",
            "Laut Peter ist die Folie überflüssig, streich das, der Kunde will es nicht.",
            "Er hat mir geschrieben, streich den letzten Satz.",
            "Achte auf Steuerzeichen, z. B. neue Zeile, Tabulator und Leerzeichen.",
            "Der Kunde wünscht Zeile 4 bzw. neue Zeile, das klären wir.",
            "Neue Zeile, bitte.",
            "Neuer Punkt, bitte.",
            "Das Wort des Tages, Stichpunkt, ist schön.",
            "Neuer.de und neuer.com sind Adressen.",
            "Ein wichtiger Stichpunkt, Budget, fehlt noch.",
            "Folie 4 ist zu voll, streich das. Folie 5 passt.",
            "Schreib an neuer.michael@firma.de und neuer.sabine@firma.de.",
            "Ein Stichpunkt: Digitalisierung, da fehlt noch etwas.",
        ])
    }

    func testNormalEnglishSentences() {
        checkUntouched("en", [
            "We need a new line in the table.",
            "New line items go into the second sheet.",
            "Add a new line, please.",
            "We launched a new product, new line, new everything.",
            "New logo, new line, new colors.",
            "Start a new paragraph here.",
            "The new paragraph, which covers liability, is fine.",
            "The heading says: New paragraph.",
            "He said \"new line\" twice.",
            "Use a heading, bullet point, or table.",
            "My main bullet point is the budget.",
            "Bullet point is a strange word.",
            "The next point, the budget, is open.",
            "Scratch that itch.",
            "Scratch that, please.",
            "Scratch that if you want.",
            "If it hurts, scratch that.",
            "It is too long, scratch that.",
            "Could you delete the last sentence?",
            "Please delete the last sentence.",
            "Delete the last sentence of the report.",
            "I told him to delete the last sentence.",
            "The text contains a newline character.",
            "The client said yesterday, scratch that.",
            "That is way over budget, scratch that, that will never work.",
            "Allowed are tab, newline, space.",
            "My favourite, bullet point, is a strange word.",
            "New line, please.",
            "The client hates the blue version, scratch that. The client wants green.",
            "Bullet point one is fine, bullet point two needs work.",
        ])
    }

    func testNormalFrenchSentences() {
        checkUntouched("fr", [
            "Il faut ajouter une nouvelle ligne dans le tableau.",
            "La nouvelle ligne de métro ouvre demain.",
            "Nouvelle ligne de produits.",
            "Il aime la pêche à la ligne.",
            "Va à la ligne après le titre.",
            "Nouveau logo, nouvelle ligne, nouvelles couleurs.",
            "C'est un nouveau point important.",
            "Nouveau point sur la situation.",
            "Efface ça du tableau.",
            "Efface ça, s'il te plaît.",
            "Si c'est faux, efface ça.",
            "C'est beaucoup trop long, efface ça.",
            "Peux-tu supprimer la dernière phrase ?",
            "Supprime la dernière phrase du contrat.",
            "Le client a dit hier, efface ça.",
            "Nouvelle ligne, s'il te plaît.",
            "Nouveau point de vente à Lyon. Nouveau point de contact à Paris.",
            "Les nouvelles lignes de bus ouvrent demain.",
        ])
    }

    func testNormalItalianSentences() {
        checkUntouched("it", [
            "Serve una nuova riga nella tabella.",
            "È a capo di una grande azienda.",
            "Siamo punto e a capo.",
            "Nuovo logo, nuova riga, nuovi colori.",
            "Questo è un nuovo punto di vista.",
            "Nuovo punto vendita a Milano.",
            "Cancella questo file.",
            "Se non serve, cancella questo.",
            "È davvero troppo lungo, cancella questo.",
            "Cancella l'ultima frase del testo.",
            "Puoi cancellare l'ultima frase?",
            "Il cliente ha detto ieri, cancella questo.",
            "Nuovo punto vendita a Milano. Nuovo punto vendita a Roma.",
            "Nuova riga, per favore.",
            "Nuovo punto vendita in centro. Nuovo punto ristoro in stazione.",
        ])
    }

    func testNormalSpanishSentences() {
        checkUntouched("es", [
            "Necesitamos una nueva línea en la tabla.",
            "La nueva línea de metro abre mañana.",
            "Nuevo logo, nueva línea, nuevos colores.",
            "Es un nuevo punto de vista.",
            "Nuevo punto de encuentro en Madrid.",
            "Borra eso de la lista.",
            "Borra eso, por favor.",
            "Si no sirve, borra eso.",
            "Es demasiado largo para mí, borra eso.",
            "Borra la última frase del texto.",
            "¿Puedes borrar la última frase?",
            "El cliente dijo ayer, borra eso.",
            "Nuevo punto de venta en Madrid. Nuevo punto de venta en Sevilla.",
            "Nueva línea, por favor.",
        ])
    }

    // MARK: Streichen

    func testDeletingWorksSentenceBySentence() {
        check("de", [
            ("Eins ist gut. Zwei ist besser. Streich das. Streich das. Drei ist am besten.", "Drei ist am besten."),
            ("Ich mag Kuchen. Ich komme am 3. Mai. Streich den letzten Satz. Ich komme am 4. Mai.", "Ich mag Kuchen. Ich komme am 4. Mai."),
            ("Das gilt z. B. für Köln. Dr. Meyer kommt auch. Streich das.", "Das gilt z. B. für Köln."),
            ("Erster Satz. Neuer Absatz. Zweiter Satz. Streich den letzten Satz. Dritter Satz.", "Erster Satz.\n\nDritter Satz."),
            ("Erster Satz. Neuer Absatz. Streich das. Zweiter Satz.", "Erster Satz. Zweiter Satz."),
            ("Liste, neuer Punkt, Milch, neuer Punkt, Eier. Streich das. Butter.", "Liste:\n- Milch\n- Butter"),
            ("Liste, neuer Punkt, Milch, neuer Punkt, streich das. Danke.", "Liste:\n- Milch Danke"),
            ("Hallo. Streich das. Streich das. Tschüss.", "Tschüss."),
            ("Das ist super. Neuer Absatz. Streich den letzten Satz. Streich das. Bis morgen.", "Bis morgen."),
        ])
        XCTAssertEqual(DictationCommands.apply("Alles falsch. Streich das.", language: "de"), "")
    }

    /// Nach einem Komma nur, wenn der Satz noch einmal anders kommt.
    // MARK: Echte Ausgaben von Parakeet

    /// Vor dem ersten Punkt einer Aufzählung lässt Parakeet das Satzzeichen oft weg.
    func testParakeetLists() {
        check("de", [
            ("Wir brauchen noch neuer Punkt, Milch, neuer Punkt, Eier, neuer Punkt, Brot.", "Wir brauchen noch\n- Milch\n- Eier\n- Brot"),
            ("Wir brauchen noch neuer Punkt. Milch. Neuer Punkt. Eier. Neuer Punkt. Brot.", "Wir brauchen noch\n- Milch\n- Eier\n- Brot"),
        ])
        checkUntouched("de", ["Heizung ist ein neuer Punkt, die Miete auch.", "Wir haben noch neuer Punkt, Milch auf dem Zettel."])
        // Ein Punkt mitten im Satz bleibt auch in einer Aufzählung stehen.
        check("de", [("Neuer Punkt, Milch, neuer Punkt, das ist ein neuer Punkt, den wir klären, neuer Punkt, Brot.",
                      "\n- Milch\n- Das ist ein neuer Punkt, den wir klären\n- Brot")])
        check("en", [("Bullet point, milk, bullet point, that is the first bullet point, as you know, bullet point, bread.",
                      "\n- Milk\n- That is the first bullet point, as you know\n- Bread")])
    }

    func testParakeetCorrections() {
        check("de", [("Das Meeting ist um 3 Uhr, streicht das, das Meeting ist um 4 Uhr.", "Das Meeting ist um 4 Uhr.")])
        checkUntouched("de", ["Das ist mir zu teuer, streich das, das ist Unsinn.", "Das Meeting ist zu lang, streich das, das Protokoll reicht."])
        checkUntouched("en", ["That is too expensive, scratch that, that is nonsense."])
    }

    func testCorrectingWithinASentence() {
        check("de", [
            ("Wir fahren zu Peter, streich das, wir fahren zu Paul.", "Wir fahren zu Paul."),
            ("Kannst du mir die Datei schicken, streich das, kannst du mir den Ordner schicken?", "Kannst du mir den Ordner schicken?"),
            ("Das Budget liegt bei 5000 Euro, streich das, bei 6000 Euro liegt das Budget.", "Bei 6000 Euro liegt das Budget."),
            ("Gut so. Wir treffen uns um drei. Streich das, wir treffen uns um vier.", "Gut so. Wir treffen uns um vier."),
            ("Liste, neuer Punkt, Milch, neuer Punkt, Eier, streich das, neuer Punkt, Käse.", "Liste:\n- Milch\n- Käse"),
        ])
        check("en", [("We meet at three, scratch that, we meet at four.", "We meet at four.")])
        check("fr", [("On se voit à 15 h, efface ça, on se voit à 16 h.", "On se voit à 16 h.")])
        check("es", [("Nos vemos a las tres. ¡Borra eso! Nos vemos a las cuatro.", "Nos vemos a las cuatro.")])
    }

    /// Wo ein Satz beginnt, entscheidet, was verloren geht: nie einer zu viel und kein Rest.
    func testOnlyTheLastSentenceIsDeleted() {
        for (text, kept) in [("Das ist gut. iPhones sind teuer.", "Das ist gut."), ("Das ist gut. www.steno.de ist da.", "Das ist gut."),
                             ("Ich weiß nicht… Vielleicht morgen.", "Ich weiß nicht…"), ("Das war 2026. Juni ist besser.", "Das war 2026."),
                             ("Gut. Er kommt um ca. 11 Uhr.", "Gut."), ("Gut. Er wohnt im 3. Stock.", "Gut."),
                             ("Gut. Wir liefern am 3. 5. 2026.", "Gut."), ("Gut. Wir starten im 2. Halbjahr.", "Gut."),
                             ("Gut. Das kostet 3 Mio. Euro.", "Gut."), ("Das Treffen ist um 10. 20 Leute kommen.", "Das Treffen ist um 10."),
                             ("Gut. Wir sehen uns am 24. 12. in Köln.", "Gut."), ("Das kostet 5 Mio. Wir sprechen morgen.", "Das kostet 5 Mio."),
                             ("Er kam um 10. Versuch es noch einmal.", "Er kam um 10."),
                             ("Gut. Das gilt inkl. Mehrwertsteuer.", "Gut.")] {
            XCTAssertEqual(DictationCommands.withoutLastSentence(text, language: "de"), kept, text)
        }
        XCTAssertEqual(DictationCommands.withoutLastSentence("Bien. Mira la pág. 5 del libro.", language: "es"), "Bien.")
        XCTAssertEqual(DictationCommands.withoutLastSentence("No lo sé… ¿Vienes mañana?", language: "es"), "No lo sé…")
    }

    func testStrikingIsNoticedForTheHistory() {
        XCTAssertTrue(DictationCommands.strikes("Um drei. Streich das. Um vier.", language: "de"))
        XCTAssertFalse(DictationCommands.strikes("Streich das. Um vier.", language: "de"), "gilt dem vorigen Diktat")
        XCTAssertFalse(DictationCommands.strikes("Um drei. Neue Zeile. Um vier.", language: "de"))
    }

    /// Whispers Schleifen werden entfernt, zweimal derselbe Befehl nicht.
    func testTheSameCommandTwiceIsNoLoop() {
        let spoken = "Eins ist gut. Zwei ist besser. Streich den letzten Satz. Streich den letzten Satz. Drei."
        XCTAssertEqual(TextCleanup.removeRepeats(spoken), spoken)
        XCTAssertEqual(DictationCommands.apply(spoken, language: "de"), "Drei.")
        XCTAssertEqual(TextCleanup.removeRepeats("Wir sind da. Wir sind da."), "Wir sind da. ")
    }

    /// Was vom vorigen Text bleibt, muss ein Anfang davon sein – nur dann lässt sich der Rest im Textfeld markieren.
    func testWithoutLastSentenceIsAlwaysAPrefix() {
        for (text, kept) in [("Eins. Zwei.", "Eins."), ("Eins.", ""), ("", ""), ("  ", ""), ("Eins.\n\nZwei. Drei.\n", "Eins.\n\nZwei."),
                             ("Eins.\n- Zwei", "Eins.\n- "), ("Eins.\n- ", ""), (" Wir kommen am 3. Mai.", ""), ("Ja! Nein? Doch", "Ja! Nein?"),
                             ("Es kostet 3.50 Euro. Gut 👍🏽 so.", "Es kostet 3.50 Euro.")] {
            let result = DictationCommands.withoutLastSentence(text, language: "de")
            XCTAssertEqual(result, kept)
            XCTAssertTrue(text.hasPrefix(result))
        }
    }

    // MARK: Das vorige Diktat

    func testDeletingAtTheStartMeansThePreviousDictation() {
        for text in ["Streich das.", "Streich das", "streich das!", "Streicht das."] {
            let spoken = DictationCommands.apply(text, language: "de")
            XCTAssertEqual(DictationCommands.retraction(in: spoken, language: "de"), .init(everything: true), text)
        }
        let more = DictationCommands.apply("Streich das, wir treffen uns um vier. Neuer Absatz. Bis dann.", language: "de")
        XCTAssertEqual(more, "Streich das, wir treffen uns um vier.\n\nBis dann.", "bleibt, wie es kam, falls es nichts zu streichen gibt")
        let correction = DictationCommands.Retraction(everything: true, rest: "Wir treffen uns um vier.\n\nBis dann.", needsCorrection: true)
        XCTAssertEqual(DictationCommands.retraction(in: more, language: "de"), correction)
        XCTAssertEqual(correction.matching("Wir treffen uns um drei. Bis dann."), correction)
        XCTAssertNil(correction.matching("Der Kunde kommt morgen."))
        XCTAssertNil(correction.matching(nil))
        let last = correction.matching("Hallo Peter. Die Rechnung kommt am Montag. Wir treffen uns um drei.")
        XCTAssertEqual(last?.everything, false, "berichtigt ist nur der letzte Satz")
        XCTAssertEqual(last?.kept(of: "Hallo Peter. Wir treffen uns um drei.", language: "de"), "Hallo Peter.")
        let list = DictationCommands.apply("Streich das. Neuer Punkt, Milch, neuer Punkt, Eier.", language: "de")
        XCTAssertEqual(list, "Streich das.\n- Milch\n- Eier")
        XCTAssertEqual(DictationCommands.retraction(in: list, language: "de"), .init(everything: true, rest: "\n- Milch\n- Eier"))
        let twice = DictationCommands.apply("Streich den letzten Satz. Streich den letzten Satz.", language: "de")
        XCTAssertEqual(DictationCommands.retraction(in: twice, language: "de"), .init(sentences: 2))
        XCTAssertNil(DictationCommands.retraction(in: "Wir treffen uns um vier. Streich das.", language: "de"))
        XCTAssertNil(DictationCommands.retraction(in: "", language: "de"))
    }

    func testWhatRemainsOfThePreviousDictation() {
        let previous = " Eins ist gut. Zwei ist besser."
        XCTAssertEqual(DictationCommands.Retraction(everything: true).kept(of: previous, language: "de"), "")
        XCTAssertEqual(DictationCommands.Retraction(sentences: 1).kept(of: previous, language: "de"), " Eins ist gut.")
        XCTAssertEqual(DictationCommands.Retraction(sentences: 2).kept(of: previous, language: "de"), "")
    }

    // MARK: Form

    func testBreaksAloneAndAtTheEdges() {
        check("de", [
            ("Neuer Absatz.", "\n\n"),
            ("Neue Zeile", "\n"),
            ("Neue Zeile. Neue Zeile.", "\n\n"),
            ("Neuer Absatz. Weiter geht es.", "\n\nWeiter geht es."),
            ("Das war es, neuer Absatz.", "Das war es\n\n"),
            ("Neuer Punkt, Milch.", "\n- Milch"),
            ("Müllerstraße 12, neue Zeile, 80331 München.", "Müllerstraße 12\n80331 München."),
            ("Liste, neuer Punkt, Milch, nächster Punkt, Eier, neuer Absatz, danke dir.", "Liste:\n- Milch\n- Eier\n\nDanke dir."),
            ("Liste, neuer Punkt, Er kommt. Sie geht. Neuer Punkt, Obst usw.", "Liste:\n- Er kommt. Sie geht.\n- Obst usw."),
            ("Schau hier, neue Zeile, www.steno.de ist da.", "Schau hier\nwww.steno.de ist da."),
            ("Er rief: „Halt!“ Neue Zeile. „Wer da?“", "Er rief: „Halt!“ Neue Zeile. „Wer da?“"),
            ("Er rief laut. Neue Zeile. „Wer da?“ fragte sie.", "Er rief laut.\n„Wer da?“ fragte sie."),
            ("Alles gut. Neuer Absatz. Und bis morgen.", "Alles gut.\n\nUnd bis morgen."),
            ("Alles gut. Neuer Absatz. Neue Ideen sind willkommen.", "Alles gut.\n\nNeue Ideen sind willkommen."),
            ("Temperatur heute, neue Zeile, -5 Grad.", "Temperatur heute\n-5 Grad."),
            ("Super gemacht. Neue Zeile. 👍", "Super gemacht.\n👍"),
            ("Liebe Grüße, neue Zeile, Alex.", "Liebe Grüße\nAlex."),
            ("Hallo Peter, neue Zeile, neue Infos zum Projekt.", "Hallo Peter,\nneue Infos zum Projekt."),
            ("Agenda: Begrüßung, neuer Punkt, Budget.", "Agenda: Begrüßung\n- Budget"),
            ("Liste, neuer Punkt, Milch, neuer Punkt, Eier. Streich das. Neuer Absatz. Danke.", "Liste:\n- Milch\n\nDanke."),
        ])
    }

    /// Nach der Anrede geht es im Deutschen klein weiter, auch nach „Hi“.
    func testForeignGreetingInGerman() {
        XCTAssertEqual(DictationCommands.apply("Hi Peter, neue Zeile, danke dir.", language: "de"), "Hi Peter,\ndanke dir.")
        XCTAssertEqual(DictationCommands.apply("Hi Peter, new line, thank you.", language: "en"), "Hi Peter,\nThank you.")
    }

    func testSwissGerman() {
        check("de", [
            ("Grüezi Frau Meier, neui Zile, danke für d Nachricht.", "Grüezi Frau Meier,\ndanke für d Nachricht."),
            ("Das isch guet. Neue Absatz. Bis morn.", "Das isch guet.\n\nBis morn."),
            ("Mir chömed am drü. Streich de letscht Satz. Mir chömed am vieri.", "Mir chömed am vieri."),
            ("Mir chömed am drü. Lösch de letzte Satz. Mir chömed am vieri.", "Mir chömed am vieri."),
            ("Hoi Peter, neui Zeile, danke dir.", "Hoi Peter,\ndanke dir."),
            ("Zwei Sache. Neue Punkt. Budget. Nächschte Punkt. Personal.", "Zwei Sache.\n- Budget\n- Personal"),
        ])
    }

    func testPlacingAtTheCursor() {
        XCTAssertEqual(DictationCommands.place("Hallo", after: "a", spaced: true), " Hallo")
        XCTAssertEqual(DictationCommands.place("Hallo", after: "", spaced: false), "Hallo")
        XCTAssertEqual(DictationCommands.place("\n\nHallo", after: ".", spaced: true), "\n\nHallo", "kein Leerzeichen vor einem Umbruch")
        XCTAssertEqual(DictationCommands.place("\n- Milch", after: "\n", spaced: false), "- Milch")
        XCTAssertEqual(DictationCommands.place("\n- Milch", after: "", spaced: false), "- Milch")
        XCTAssertEqual(DictationCommands.place("\n- Milch", after: "a", spaced: true), "\n- Milch")
        XCTAssertEqual(DictationCommands.place("\n- Milch", after: nil, spaced: true), "\n- Milch")
        XCTAssertEqual(DictationCommands.place("\nHallo", after: "", spaced: false), "\nHallo", "ausdrücklich gewünscht")
    }

    func testEveryLanguageHasEveryCommand() {
        for language in SpeechLanguage.allCases where language != .automatic {
            let kinds = DictationCommands.phrases[language.whisperCode]?.map(\.kind)
            XCTAssertEqual(kinds, [.paragraph, .line, .bullet, .nextBullet, .deleteThat, .deleteSentence], language.rawValue)
        }
    }

    /// Jede Schreibweise aus der Tabelle funktioniert, für sich gesprochen.
    func testEveryWordingWorks() {
        for (language, commands) in DictationCommands.phrases {
            for (kind, wording) in commands {
                for phrase in wording {
                    let spoken = "Wort eins zwei drei. " + (kind == .nextBullet ? DictationCommands.phrases[language]![2].wording[0] + ". Milch. " : "")
                    let result = DictationCommands.apply(spoken + phrase + ". Ende.", language: language)
                    XCTAssertFalse(result.contains(phrase), "\(language): \(phrase) → \(result)")
                    XCTAssertTrue(result.contains("Ende"), phrase)
                }
            }
        }
    }

    func testStaysFast() {
        let long = String(repeating: "wir sprechen lange, neue Zeile, ohne punkt und komma neue Zeile weiter. ", count: 400)
        let start = Date()
        _ = DictationCommands.apply(long, language: "auto")
        XCTAssertLessThan(Date().timeIntervalSince(start), 1.0)
    }
}
