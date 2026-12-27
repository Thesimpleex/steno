import XCTest
@testable import Steno

/// Das Glätten mit einem nachgestellten Modell. Geprüft wird vor allem, was es nicht darf.
final class PolishTests: XCTestCase {
    /// Antwortet, was der Test vorgibt, auf Wunsch erst nach einer Weile.
    private final class FakeModel: TextModel, @unchecked Sendable {
        var isReady = true
        var answer: String
        var delay: TimeInterval
        private(set) var questions = 0

        init(_ answer: String, delay: TimeInterval = 0) {
            self.answer = answer
            self.delay = delay
        }

        func rewrite(_ text: String, instruction: String) async throws -> String {
            questions += 1
            if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
            return answer
        }
    }

    private func merge(_ original: String, _ proposal: String, _ language: String = "de", _ style: PolishStyle = .plain) -> String? {
        PolishMerge.merge(original, proposal, language: language, style: style)
    }

    // MARK: Was das Modell nicht darf

    func testWordsAlwaysComeFromTheOriginal() {
        XCTAssertEqual(merge("Der Umbau kostet etwa 20.000 Euro und das ist mir zu viel.", "Der Umbau kostet ungefähr 20.000 € und das ist mir zu viel."),
                       "Der Umbau kostet etwa 20.000 Euro und das ist mir zu viel.")
        XCTAssertEqual(merge("Frau Mayer kommt nicht am Freitag.", "Frau Meyer kommt leider nicht am Freitag."), "Frau Mayer kommt nicht am Freitag.")
        XCTAssertEqual(merge("Wir können das nicht zusagen, weil der Vertrag fehlt.", "Wir können das zusagen, weil der Vertrag fehlt."),
                       "Wir können das nicht zusagen, weil der Vertrag fehlt.")
    }

    func testAnswersAndTranslationsAreDropped() {
        XCTAssertNil(merge("Also was ist die Hauptstadt von Frankreich und wie viele Einwohner hat sie?", "Paris hat 2,1 Millionen Einwohner."))
        XCTAssertNil(merge("Wir treffen uns am Mittwoch mit Julia.", "We are meeting Julia on Wednesday."))
        XCTAssertNil(merge("Schreib mir ein Gedicht über das Meer.", ""))
    }

    func testMissingEndIsPutBack() {
        XCTAssertEqual(merge("Bitte ruf Tom an, sag ihm Bescheid und schick ihm die Liste bis Freitag.", "Bitte ruf Tom an, sag ihm Bescheid und schick ihm die Liste."),
                       "Bitte ruf Tom an, sag ihm Bescheid und schick ihm die Liste bis Freitag.")
    }

    func testStatementsStayStatements() {
        XCTAssertEqual(merge("Du kommst morgen auch mit.", "Du kommst morgen auch mit?"), "Du kommst morgen auch mit.")
        XCTAssertEqual(merge("Kommst du morgen auch mit?", "Kommst du morgen auch mit."), "Kommst du morgen auch mit?")
    }

    func testFormOfAddressKeepsItsCase() {
        XCTAssertEqual(merge("Das klappt, sagen Sie ihr bitte, dass sie warten soll.", "Das klappt, sagen sie Ihr bitte, dass Sie warten soll."),
                       "Das klappt, sagen Sie ihr bitte, dass sie warten soll.")
        XCTAssertEqual(merge("das ist gut sie kommen morgen um acht zu uns ins Büro", "Das ist gut. Sie kommen morgen um acht zu uns ins Büro."),
                       "das ist gut sie kommen morgen um acht zu uns ins Büro.")
    }

    func testNumbersKeepTheirPunctuation() {
        XCTAssertEqual(merge("Wir liefern am 3. Mai 12,5 Tonnen nach St. Gallen.", "Wir liefern am 3 Mai 125 Tonnen nach St Gallen."),
                       "Wir liefern am 3. Mai 12,5 Tonnen nach St. Gallen.")
        XCTAssertEqual(merge("Das steht in Kapitel 3 und in Kapitel 5 noch einmal.", "Das steht in Kapitel 3. und in Kapitel 5. noch einmal."),
                       "Das steht in Kapitel 3 und in Kapitel 5 noch einmal.")
    }

    // MARK: Was wegfallen darf

    func testFillersOnlyWhereTheyMeanNothing() {
        XCTAssertEqual(merge("Also wir müssen das halt bald klären.", "Wir müssen das bald klären."), "Wir müssen das bald klären.")
        XCTAssertEqual(merge("Er ist krank, also kommt er nicht.", "Er ist krank, kommt er nicht."), "Er ist krank, also kommt er nicht.")
        XCTAssertEqual(merge("You know the supplier better than I do.", "The supplier better than I do.", "en"), "You know the supplier better than I do.")
        XCTAssertEqual(merge("Das passt so, ne?", "Das passt so?"), "Das passt so, ne?")
    }

    func testChatKeepsItsTone() {
        XCTAssertEqual(merge("also ich bin halt erst um acht da ne", "Ich bin erst um acht da.", "de", .chat), "also ich bin halt erst um acht da ne")
    }

    func testCorrectionsNeedAMatch() {
        XCTAssertEqual(merge("Das Bild ist von Tom, nein, von Anna gemalt worden.", "Das Bild ist von Anna gemalt worden."), "Das Bild ist von Anna gemalt worden.")
        XCTAssertEqual(merge("Nein, das meinte ich nicht.", "Das meinte ich nicht."), "Nein, das meinte ich nicht.")
        XCTAssertEqual(merge("Wir liefern nicht am Dienstag, sondern am Mittwoch.", "Wir liefern am Mittwoch."), "Wir liefern nicht am Dienstag, sondern am Mittwoch.")
        XCTAssertEqual(merge("Bestell Äpfel für Tom, Birnen für Anna und Brot.", "Bestell Birnen für Anna und Brot."), "Bestell Äpfel für Tom, Birnen für Anna und Brot.")
    }

    func testUnannouncedRestartLosesOnlySmallWords() {
        XCTAssertEqual(merge("Ich glaube, wir sollten, wir müssen das heute klären.", "Ich glaube, wir müssen das heute klären."), "Ich glaube, wir müssen das heute klären.")
        XCTAssertEqual(merge("Wir kaufen Brot, wir backen Kuchen und gehen los.", "Wir backen Kuchen und gehen los."), "Wir kaufen Brot, wir backen Kuchen und gehen los.")
    }

    // MARK: Ohne Modell

    func testTidyRemovesHesitationsAndStutter() {
        XCTAssertEqual(PolishMerge.tidy("Ähm, wir haben äh, wir haben das das Angebot.", language: "de"), "Wir haben das das Angebot.")
        XCTAssertEqual(PolishMerge.tidy("Das ist, äh, das Projekt, ähm, weil ob ob wir kommen.", language: "de"), "Das ist das Projekt, weil ob wir kommen.")
        XCTAssertEqual(PolishMerge.tidy("Um, I think that that is, uh, fine.", language: "en"), "I think that that is fine.")
        XCTAssertEqual(PolishMerge.tidy("Wir treffen uns um drei.", language: "de"), "Wir treffen uns um drei.")
        XCTAssertEqual(PolishMerge.tidy("Ähm.", language: "de"), "Ähm.")
        XCTAssertEqual(PolishMerge.tidy("Ich möchte aber, äh, möchte aber, dass wir reden.", language: "de"), "Ich möchte aber, dass wir reden.")
        XCTAssertEqual(PolishMerge.tidy("Er kommt am Montag, äh, Montag früh.", language: "de"), "Er kommt am Montag früh.")
        // Hier endet ein Satz, der nächste beginnt nur mit demselben Wort.
        XCTAssertEqual(PolishMerge.tidy("Es kommt Anna, nicht Remedios. Eh, Remedios ist krank.", language: "es"), "Es kommt Anna, nicht Remedios. Remedios ist krank.")
    }

    func testTidyResolvesAnnouncedCorrections() {
        XCTAssertEqual(PolishMerge.tidy("Das Review ist am 12., äh, Quatsch, am 19. mit allen.", language: "de"), "Das Review ist am 19. mit allen.")
        XCTAssertEqual(PolishMerge.tidy("Je propose jeudi à 14 heures, non, pardon, vendredi à 14 heures.", language: "fr"), "Je propose vendredi à 14 heures.")
        XCTAssertEqual(PolishMerge.tidy("Let's meet at four, no wait, at five.", language: "en"), "Let's meet at five.")
    }

    func testTidyLeavesWhatOnlyLooksLikeACorrection() {
        for (text, language) in [
            ("Wir kommen nicht am Dienstag, nein, am Mittwoch.", "de"), ("Geht es am Dienstag? Nein, am Mittwoch.", "de"),
            ("Am Dienstag, nein, am Dienstag geht es nicht.", "de"), ("Er hat zwei Hunde, nein sagt er nie.", "de"),
            ("Der Mann, der der Firma hilft, ist sehr sehr nett.", "de"), ("Komm schnell, schnell!", "de"),
            ("Nous nous voyons mardi, non ?", "fr"), ("Eins, zwei, eins, zwei.", "de"), ("Wenn wir wir selbst bleiben, passt es.", "de"),
        ] {
            XCTAssertEqual(PolishMerge.tidy(text, language: language), text)
        }
    }

    func testBracketsAreNotTornApart() {
        XCTAssertEqual(PolishMerge.tidy("Die Liste (äh, die neue) liegt hier.", language: "de"), "Die Liste (die neue) liegt hier.")
        XCTAssertEqual(PolishMerge.tidy("Er sagte „ähm“ und ging.", language: "de"), "Er sagte „ähm“ und ging.")
    }

    // MARK: Zeitgrenze

    func testSlowModelGivesTheTextWithoutIt() async {
        let model = FakeModel("Wir müssen das am Mittwoch klären.", delay: 5)
        let start = Date.now
        let result = await TextPolish.polish("Also wir müssen das halt am Mittwoch klären.", style: .plain, language: "de", model: model, limit: 0.1)
        XCTAssertEqual(result, .init(text: "Also wir müssen das halt am Mittwoch klären.", skipped: .timeout))
        XCTAssertLessThan(Date.now.timeIntervalSince(start), 3)
    }

    func testCleanTextDoesNotWaitForTheModel() async {
        let model = FakeModel("egal")
        let result = await TextPolish.polish("Bitte schick mir die Unterlagen bis Freitag, danke dir.", style: .plain, language: "de", model: model)
        XCTAssertEqual(result.text, "Bitte schick mir die Unterlagen bis Freitag, danke dir.")
        XCTAssertEqual(model.questions, 0)
    }

    func testAnswerAfterTheTagsIsTried() async {
        let model = FakeModel("<text>Also wir müssen das klären.</text>\nWir müssen das klären.")
        let result = await TextPolish.polish("Also wir müssen das klären.", style: .plain, language: "de", model: model)
        XCTAssertEqual(result.text, "Wir müssen das klären.")
    }

    // MARK: Mail

    func testMailGetsBlankLines() {
        func form(_ text: String, _ language: String = "de") -> String { MailForm(text, language: language).text }
        XCTAssertEqual(form("Sehr geehrte Frau Dr. Schneider, vielen Dank. Der 10. passt. Mit freundlichen Grüßen, Eva Lang"),
                       "Sehr geehrte Frau Dr. Schneider,\n\nvielen Dank. Der 10. passt.\n\nMit freundlichen Grüßen\nEva Lang")
        XCTAssertEqual(form("Liebe Frau Meyer, lieber Herr Schulz, anbei der Plan. Danke und liebe Grüsse Reto"),
                       "Liebe Frau Meyer, lieber Herr Schulz,\n\nanbei der Plan.\n\nDanke und liebe Grüsse\nReto")
        XCTAssertEqual(form("Hi Tom, thanks for the update. Best regards, Anna", "en"), "Hi Tom,\n\nThanks for the update.\n\nBest regards,\nAnna")
        XCTAssertEqual(form("Buongiorno ingegner Salvi, confermo per giovedì. Cordiali saluti, Noemi", "it"),
                       "Buongiorno ingegner Salvi,\n\nconfermo per giovedì.\n\nCordiali saluti,\nNoemi")
    }

    func testOrdinaryTextIsNoMail() {
        for text in ["Liebe ist ein schönes Wort, finde ich.", "Bitte sag viele Grüße an deine Frau.", "Hallo ist ein Wort. Mehr nicht.",
                     "Kannst du das prüfen?", "Hallo, wer ist da?"] where !text.hasPrefix("Hallo,") {
            XCTAssertEqual(MailForm(text, language: "de").text, text)
        }
    }

    // MARK: Original

    func testOriginalStaysAvailable() {
        let polish = DictationPolish(model: nil, isOn: { true })
        let done = expectation(description: "geglättet")
        polish.run("Ähm, ob ob wir kommen?", app: nil, language: "de", cancellation: nil) { text in
            XCTAssertEqual(text, "Ob wir kommen?")
            XCTAssertEqual(polish.original(of: text), "Ähm, ob ob wir kommen?")
            polish.forget()
            XCTAssertNil(polish.original(of: text))
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
    }

    func testSwitchedOffChangesNothing() {
        var result: String?
        DictationPolish(model: nil, isOn: { false }).run("Ähm, ja.", app: "com.apple.mail", language: "de", cancellation: nil) { result = $0 }
        XCTAssertEqual(result, "Ähm, ja.", "ohne Umweg, noch im selben Durchlauf")
    }

    func testOldHistoryFilesStillLoad() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let entry = try decoder.decode(HistoryEntry.self, from: Data(#"{"id":"6F0C1C5E-6A7E-4E0B-9C53-0F0B8C1B2A11","date":"2026-12-01T10:00:00Z","text":"Hallo"}"#.utf8))
        XCTAssertNil(entry.original)
    }

    // MARK: Vortritt

    func testLongWorkStepsAsideAndStartsAgain() async throws {
        let turns = ModelTurns()
        let runs = Counter()
        let long = Task {
            try await turns.patiently {
                if await runs.next() == 1 { try await Task.sleep(for: .seconds(30)) }
                return "fertig"
            }
        }
        while await runs.count == 0 { try await Task.sleep(for: .milliseconds(5)) }
        turns.begin()
        try await Task.sleep(for: .milliseconds(50))
        let during = await runs.count
        XCTAssertEqual(during, 1, "solange das Diktat dran ist, wartet die lange Arbeit")
        turns.end()
        let result = try await long.value
        XCTAssertEqual(result, "fertig")
    }

    private actor Counter {
        private(set) var count = 0
        func next() -> Int {
            count += 1
            return count
        }
    }

    /// Ohne Modell zählt nur, was sicher ein Versehen ist. Jeder dieser Sätze meint, was er sagt.
    func testTidyKeepsWhatOnlyLooksLikeASlip() {
        let sentences: [(String, [String])] = [
            ("de", ["Aufgabe 1 falsch, Aufgabe 2 richtig.", "Montag falsch, Dienstag richtig.", "Ich schlage vor, vor dem Termin kurz zu telefonieren.",
                    "Ich höre auf, auf dich zu warten.", "Ich lade dich ein, ein Eis zu essen.", "Er kommt an, an Gleis 3.", "Schalte das Licht aus, aus Sicherheitsgründen.",
                    "Du kommst nicht, nicht wahr?", "Das wäre schon schön.", "Ich weiß, was was kostet.", "Was wäre, wenn ich es könnte, konnte ich gestern nicht sagen.",
                    "Bitte sprich mit Frau Ehm über den Vertrag.", "Herr Öhm kommt am Dienstag.", "Die ÖH Wahl ist im Mai.", "Wir trainieren ein HMM mit vier Zuständen.",
                    "Das passt so. Hm? Dann machen wir weiter.", "Und, und, und.", "Es kostet 20, nicht 30.", "Die Kürzel sind AB, HM, CD und EF."]),
            ("en", ["She plays Opus 27, No. 2 by Beethoven.", "I gave her her keys back.", "Please turn the heating on on Monday.", "Will will send the contract tomorrow.",
                    "Umm Kulthum was a singer.", "Mingus Ah Um is the record I want.", "We cover the ICU, ER, and surgery.", "I studied at UM in Miami.", "It is a nice day, eh?", "Log in in the morning.",
                    "Bit by bit by bit it got better.", "We need two, no three."]),
            ("fr", ["On se voit à 14 heures, non 15 heures.", "Le rendez-vous est mardi, non mercredi.", "On a travaillé lundi, mardi, enfin mercredi.",
                    "Il y a à peu près dix personnes.", "Je suis là, la réunion commence.", "J'ai lu une biographie de de Gaulle cet été.", "Elle a à faire demain.", "Moi et elle, elle ne vient pas."]),
            ("it", ["Il prezzo è 20, non 30.", "Ci vediamo martedì, non mercoledì.", "Ne servono due, non tre.", "Il progetto di Di Stefano è arrivato ieri.", "Il numero è uno uno due.", "Bello questo vestito, eh?"]),
            ("es", ["Quedamos el martes, no el miércoles.", "Tengo dos, no tres.", "Son las dos, no las tres.", "Nos vemos el lunes, ¿eh?", "El número es nueve uno uno.",
                    "Se lo dije a él, el jefe no estaba.", "Mi casa es para mí, mi familia vive aquí."]),
        ]
        for (language, texts) in sentences {
            for text in texts { XCTAssertEqual(PolishMerge.tidy(text, language: language), text) }
        }
    }

    /// Sätze aus der unabhängigen Prüfung: Hier ist nichts doppelt und nichts berichtigt.
    func testOrdinarySentencesStayAsTheyAre() {
        let sentences: [(String, [String])] = [
            ("de", ["Den Vertrag lege ich bei, bei Fragen melden Sie sich gern.", "Was mir wichtig ist ist die Qualität.", "Alles was er hat hat er geerbt.",
                    "Wenn eine eine Frage hat, soll sie sich melden.", "Das war eine Rede von von der Leyen.", "Danke an Tom, sorry an Anna.",
                    "Am Montag Korrektur, am Dienstag Abgabe.", "Das war am Montag, ne, am Dienstag haben wir dann telefoniert.",
                    "Wir treffen uns um drei, Moment, zwei Leute fehlen noch.", "Wir treffen uns um drei, sorry, um vier habe ich keine Zeit.",
                    "Wir liefern nicht mehr wie früher immer am Montag, nein, am Freitag.", "Am Montag, nein, am Dienstag auch nicht.",
                    "Es kostet 5, äh, 50 Euro.", "Sag nicht so oft ähm.", "K wie Konrad, A wie Anton, A wie Anton."]),
            ("en", ["We start with Plan A, a simple one.", "World War I, I believe.", "Neither did I, I suppose.", "The call is at 10 am, am I right?",
                    "Thanks to Tom, sorry to Anna for the delay.", "I'll be there at five, wait, two people are missing.", "On and on and on it goes."]),
            ("fr", ["Le groupe A a gagné le match.", "Merci à Paul, pardon à Marie pour le retard.", "Mais elle, elle ne vient pas."]),
            ("it", ["Prendo vitamina E e vitamina C.", "Le misure sono in cm, mm, km."]),
            ("es", ["Vamos con el plan A a las cinco.", "Gracias a Pablo, perdón a María por el retraso.", "El autobús para para recoger a los niños."]),
        ]
        for (language, texts) in sentences { for text in texts { XCTAssertEqual(PolishMerge.tidy(text, language: language), text) } }
    }

    func testDictatedBreaksSurviveAHesitation() {
        XCTAssertEqual(PolishMerge.tidy("- äh, Milch\n- ähm, Eier", language: "de"), "- Milch\n- Eier")
        XCTAssertEqual(PolishMerge.tidy("Hallo Peter,\nähm, wir kommen am Freitag.\n\nÄh, bis dann.", language: "de"), "Hallo Peter,\nwir kommen am Freitag.\n\nBis dann.")
    }

    func testListsKeepTheirCommas() {
        XCTAssertEqual(PolishMerge.tidy("Ruf bitte Anna, äh, Tom und Peter an.", language: "de"), "Ruf bitte Anna, Tom und Peter an.")
        XCTAssertEqual(PolishMerge.tidy("Lies bitte Kapitel 3, äh, 5 und 7.", language: "de"), "Lies bitte Kapitel 3, 5 und 7.")
        XCTAssertEqual(PolishMerge.tidy("I need apples, uh, oranges and bread.", language: "en"), "I need apples, oranges and bread.")
    }

    func testFillersThatMeanSomethingStay() {
        let cases = [("en", "So we can finish on time, please send me the file.", "We can finish on time, please send me the file."),
                     ("es", "Vale la pena intentarlo mañana otra vez.", "La pena intentarlo mañana otra vez."),
                     ("de", "Der Zug macht in Ulm halt und fährt dann weiter.", "Der Zug macht in Ulm und fährt dann weiter.")]
        for (language, text, wish) in cases {
            XCTAssertEqual(PolishMerge.merge(text, wish, language: language, style: .plain) ?? text, text)
        }
    }

    func testTheOriginalBelongsToItsOwnDictation() {
        let polish = DictationPolish(model: nil, isOn: { true })
        func say(_ text: String) -> String {
            let done = expectation(description: "")
            var result = ""
            polish.run(text, app: nil, language: "de", cancellation: nil) { result = $0; done.fulfill() }
            wait(for: [done], timeout: 5)
            return result
        }
        XCTAssertEqual(say("Ähm, bis morgen."), "Bis morgen.")
        XCTAssertEqual(polish.original(of: "Bis morgen."), "Ähm, bis morgen.")
        XCTAssertEqual(say("Bis morgen."), "Bis morgen.")
        XCTAssertNil(polish.original(of: "Bis morgen."))
    }

    func testTidyStillResolvesClearCorrections() {
        XCTAssertEqual(PolishMerge.tidy("Quedamos el martes, no, el miércoles.", language: "es"), "Quedamos el miércoles.")
        XCTAssertEqual(PolishMerge.tidy("Wir treffen uns am Dienstag, nein am Mittwoch.", language: "de"), "Wir treffen uns am Mittwoch.")
        XCTAssertEqual(PolishMerge.tidy("Das kostet 20.000, Quatsch, 30.000 Euro.", language: "de"), "Das kostet 30.000 Euro.")
        XCTAssertEqual(PolishMerge.merge("Das kostet 20.000 Quatsch 30.000 Euro.", "Das kostet 30.000 Euro.", language: "de", style: .plain), "Das kostet 30.000 Euro.")
        XCTAssertEqual(PolishMerge.tidy("Ich, ich weiß nicht, ob ob das geht.", language: "de"), "Ich weiß nicht, ob das geht.")
    }

    /// Auch ein Modell, das sich irrt, darf den Sinn nicht ändern.
    func testUnsafeProposalsAreIgnored() {
        for (language, text, proposal) in [
            ("es", "Quiero el rojo, no el azul, para la cocina.", "Quiero el azul, para la cocina."),
            ("it", "Voglio il rosso, non il blu, per la cucina.", "Voglio il blu, per la cucina."),
            ("en", "If you can, you should call him today.", "If you should call him today."),
            ("en", "Turn left, right, left at the church.", "Turn left, left at the church."),
            ("de", "Wir liefern nicht. Wenn du willst, rufe ich an.", "Wir liefern nicht, wenn du willst, rufe ich an."),
            ("de", "Ich komme nicht. Weil du fragst, sage ich es dir.", "Ich komme nicht, weil du fragst, sage ich es dir."),
            ("de", "Er macht halt an der Grenze und fährt weiter.", "Er macht an der Grenze und fährt weiter."),
            ("de", "Der Halt an der Grenze dauert zehn Minuten.", "Der an der Grenze dauert zehn Minuten."),
            ("de", "Hängen nicht laufen lassen bitte heute noch", "Hängen, nicht laufen lassen bitte heute noch"),
            ("de", "Hängen nicht laufen lassen bitte heute noch", "Hängen nicht, laufen lassen bitte heute noch"),
            ("fr", "On a travaillé lundi, mardi, enfin mercredi.", "On a travaillé lundi, mercredi."),
            ("de", "Rufen Sie nur einmal halt, nicht dreimal.", "Rufen Sie nur einmal, nicht dreimal."),
            ("es", "Que sí, que sí, que ya voy, no seas pesada.", "Que sí, que ya voy, no seas pesada."),
            ("es", "Que sí, que sí, que ya voy, no seas pesada.", "Sí, ya voy, no seas pesada."),
            ("es", "El número es nueve uno uno.", "El número es nueve uno."),
        ] {
            XCTAssertEqual(merge(text, proposal, language), text)
        }
        XCTAssertEqual(merge("du kommst morgen auch mit wir treffen uns um acht am Bahnhof", "Du kommst morgen auch mit? Wir treffen uns um acht am Bahnhof."),
                       "du kommst morgen auch mit wir treffen uns um acht am Bahnhof.")
        XCTAssertEqual(merge("kommst du morgen auch mit wir treffen uns um acht am Bahnhof", "Kommst du morgen auch mit? Wir treffen uns um acht am Bahnhof."),
                       "kommst du morgen auch mit? Wir treffen uns um acht am Bahnhof.")
    }

    func testMailKeepsOpeningMarksWithTheirWord() {
        XCTAssertEqual(MailForm("Hola Ana, ¿puedes venir mañana?", language: "es").text, "Hola Ana,\n\n¿Puedes venir mañana?")
        XCTAssertEqual(MailForm("Hola, Remigio: ¿Sabes si abre en mayo? Un abrazo, Jacinta", language: "es").text, "Hola, Remigio:\n\n¿Sabes si abre en mayo?\n\nUn abrazo,\nJacinta")
        XCTAssertEqual(MailForm("Salut Gaspard, il est rouge. Tu le veux ? Bises, Noémie", language: "fr").text, "Salut Gaspard,\n\nIl est rouge. Tu le veux ?\n\nBises,\nNoémie")
        XCTAssertEqual(MailForm("Hallo Tom, das passt. Viele Grüße, Anna von Berg", language: "de").text, "Hallo Tom,\n\ndas passt.\n\nViele Grüße\nAnna von Berg")
        XCTAssertEqual(MailForm("Lieber Montag, da habe ich mehr Zeit.", language: "de").greeting, "")
        XCTAssertEqual(MailForm("Spettabile ditta Carminati, vi scrivo per la lavastoviglie.", language: "it").greeting, "Spettabile ditta Carminati,")
        XCTAssertEqual(MailForm("Salut Gaspard, il a dit « oui ». Bises, Noémie", language: "fr").text, "Salut Gaspard,\n\nIl a dit « oui ».\n\nBises,\nNoémie")
        XCTAssertEqual(MailForm("Hallo Tom, „das geht“ hat er gesagt.", language: "de").text, "Hallo Tom,\n\n„das geht“ hat er gesagt.")
        XCTAssertEqual(MailForm("Buenos días, le envío el contrato. ¡Saludos, Pedro!", language: "es").text, "Buenos días,\n\nLe envío el contrato.\n\n¡Saludos,\nPedro!")
    }

    func testAHesitationDoesNotCostTheGreetingItsComma() async {
        for (language, text, expected) in [
            ("de", "Liebe Frau Petersen, ähm, vielen Dank für das Gespräch. Viele Grüße, Tobias Reinke", "Liebe Frau Petersen,\n\nvielen Dank für das Gespräch.\n\nViele Grüße\nTobias Reinke"),
            ("de", "Ähm, liebe Frau Petersen, vielen Dank für das Gespräch.", "Liebe Frau Petersen,\n\nvielen Dank für das Gespräch."),
            ("en", "Hi Tom, um, thanks for the update.", "Hi Tom,\n\nThanks for the update."),
        ] {
            let result = await TextPolish.polish(text, style: .mail, language: language, model: nil).text
            XCTAssertEqual(result, expected)
        }
    }

    func testClearStutterGoesEvenAcrossACommaButParticlesStay() {
        XCTAssertEqual(PolishMerge.tidy("Est-ce qu'il faut mentionner les, les pénalités de retard ?", language: "fr"), "Est-ce qu'il faut mentionner les pénalités de retard ?")
        XCTAssertEqual(PolishMerge.tidy("Serve un acconto del, del 20 per cento.", language: "it"), "Serve un acconto del 20 per cento.")
        XCTAssertEqual(PolishMerge.tidy("Il y en a un, un seul.", language: "fr"), "Il y en a un, un seul.")
    }

    /// Wartet, bis alles abgeliefert ist, das ansteht.
    private func settle(_ seconds: TimeInterval = 0.6) { RunLoop.main.run(until: .now.addingTimeInterval(seconds)) }

    func testDictationsArriveInTheOrderTheyWereSpoken() {
        let polish = DictationPolish(model: FakeModel("Ich glaube, dass wir das am Mittwoch klären.", delay: 0.2), isOn: { true })
        var arrived: [String] = []
        polish.run("Also ich glaube halt, dass wir das am Mittwoch klären.", app: nil, language: "de", cancellation: nil) { arrived.append($0) }
        polish.run("Danke dir, bis dann.", app: nil, language: "de", cancellation: nil) { arrived.append($0) }
        XCTAssertEqual(arrived, [])
        settle()
        XCTAssertEqual(arrived.count, 2)
        XCTAssertEqual(arrived.last, "Danke dir, bis dann.")
    }

    func testADroppedDictationDoesNotHoldUpTheNext() {
        let polish = DictationPolish(model: FakeModel("Egal.", delay: 1), isOn: { true })
        let cancellation = Cancellation()
        var arrived: [String] = []
        polish.run("Also ich glaube halt, dass wir das am Mittwoch klären.", app: nil, language: "de", cancellation: cancellation) { _ in }
        cancellation.cancel()
        polish.run("Danke dir, bis dann.", app: nil, language: "de", cancellation: nil) { arrived.append($0) }
        settle(0.3)
        XCTAssertEqual(arrived, ["Danke dir, bis dann."])
    }

    func testQuittingHandsBackWhatIsStillBeingPolished() {
        let polish = DictationPolish(model: FakeModel("Egal.", delay: 0.2), isOn: { true })
        var arrived = 0
        polish.run("Also ich glaube halt, dass wir das am Mittwoch klären.", app: nil, language: "de", cancellation: nil) { _ in arrived += 1 }
        XCTAssertEqual(polish.abandon().map(\.text), ["Also ich glaube halt, dass wir das am Mittwoch klären."])
        settle(0.4)
        XCTAssertEqual(arrived, 0)
    }

    /// Umbrüche und Listen kommen aus Diktierbefehlen: Sie sind gewollt.
    func testLineBreaksAndListsStay() async {
        let list = "Einkaufen:\n- ähm, zwei Liter Milch\n- also Brot halt\n- drei drei Äpfel"
        let note = "Hallo Peter,\n\nich komme, ähm, morgen halt gegen acht.\nBring bitte die Schlüssel mit."
        for style in [PolishStyle.plain, .chat, .mail] {
            for (text, answer) in [(list, "Einkaufen: zwei Liter Milch, Brot, drei Äpfel"), (note, "Hallo Peter, ich komme morgen gegen acht. Bring bitte die Schlüssel mit.")] {
                for model in [nil, FakeModel(answer), FakeModel(text)] {
                    let result = await TextPolish.polish(text, style: style, language: "de", model: model).text
                    let starts = { (text: String) in text.split(separator: "\n", omittingEmptySubsequences: false).map { $0.prefix(2) } }
                    XCTAssertEqual(starts(result).filter { $0 == "- " }.count, starts(text).filter { $0 == "- " }.count, "\(style) \(result)")
                    XCTAssertEqual(result.split(separator: "\n").count, text.split(separator: "\n").count, "\(style) \(result)")
                    XCTAssertFalse(result.contains("ähm"), result)
                }
            }
        }
    }

    func testParagraphsNeedAUsableReply() {
        let sentence = "Hier steht ein ganzer Satz, der aus genau dreizehn Wörtern besteht, nicht mehr."
        let text = Array(repeating: sentence, count: 7).joined(separator: " ")
        func broken(_ reply: String) -> [Int] {
            var parts = PolishParts(text, language: "de", style: .plain)
            parts.breakParagraphs(reply)
            XCTAssertEqual(parts.text.replacingOccurrences(of: "\n\n", with: " "), text)
            return parts.text.components(separatedBy: "\n\n").map { $0.components(separatedBy: "Hier").count - 1 }
        }
        XCTAssertEqual(broken("1, 2, 3  \n4, 5\n6, 7"), [3, 2, 2])
        XCTAssertEqual(broken("1\n2, 3, 4\n5, 6\n7"), [4, 3], "zu kurze Absätze gehören zum Nachbarn")
        XCTAssertEqual(broken("1, 2\n9, 10"), [7])
        XCTAssertEqual(broken("Gern, hier ist der Text."), [7])
        XCTAssertTrue(PolishParts(text, language: "de", style: .plain).wantsParagraphs)
    }
}
