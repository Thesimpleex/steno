import NaturalLanguage
import XCTest
@testable import Steno

final class MeetingSummaryTests: XCTestCase {
    /// Antwortet je nach Frage mit festem Text; Rückfragen zu einzelnen Punkten beantwortet es mit `verdict`.
    private final class Model: LocalTextModel, @unchecked Sendable {
        var replies: [String: String] = [:]
        var verdict: (String) -> String = { _ in "A" }
        private(set) var asked: [(question: String, text: String)] = []
        var isReady = true
        /// Scheitert, solange das wahr ist.
        var fails: (_ question: String, _ text: String) -> Bool = { _, _ in false }
        var characterLimit: Int { 12_000 }
        func prepare(instruction: String) {}
        func rewrite(_ text: String, instruction: String) async throws -> String { try await rewritePatiently(text, instruction: instruction) }
        func rewritePatiently(_ text: String, instruction: String) async throws -> String {
            asked.append((instruction, text))
            if fails(instruction, text) { throw CocoaError(.featureUnsupported) }
            if let reply = replies[instruction] { return reply }
            return instruction.contains("A: ") ? verdict(text) : "keine"
        }
    }

    private let german = SummaryPrompt.language("de")
    private let model = Model()

    private let lines: [MeetingSummarizer.Line] = [
        .init(offset: 0, speaker: .you, text: "Guten Morgen, fangen wir mit dem Umzug an."),
        .init(offset: 10, speaker: .others, text: "Dann ziehen wir am 4. Juli in das neue Büro um, einverstanden?"),
        .init(offset: 20, speaker: .you, text: "Einverstanden, so machen wir das."),
        .init(offset: 30, speaker: .others, text: "Petra, du bestellst bitte die Kartons bis Freitag."),
        .init(offset: 40, speaker: .you, text: "Ich rufe die Spedition an."),
        .init(offset: 50, speaker: .others, text: "Die Miete steigt dort auf 3.200 Euro im Monat."),
        .init(offset: 60, speaker: .others, text: "Kleine Pause, der Kaffee ist fertig."),
        .init(offset: 70, speaker: .others, text: "Noch einmal zum Umzug, das war vorhin falsch: Wir ziehen am 18. Juli um, nicht am 4. Juli."),
    ]

    private func summarize() async throws -> MeetingSummary {
        try await MeetingSummarizer(model: model, language: "de").summarize(lines)
    }

    // MARK: Gezielte Nachfragen

    func testPassingPromisesBecomeTasks() async throws {
        let followUp = SummaryFollowUp.language("de")
        model.replies[followUp.promise] = "die Spedition anrufen | –\nnichts"
        let tasks = try await summarize().tasks
        XCTAssertEqual(tasks.map(\.text), ["die Spedition anrufen"])
        XCTAssertEqual(tasks.first?.isYours, true, "Was der Mensch am Mikrofon selbst zusagt, ist seine Aufgabe.")
        XCTAssertEqual(model.asked.filter { $0.question == followUp.promise }.count, 1, "Gefragt wird nur, wo jemand etwas zusagt.")
    }

    func testANamedTaskWithoutADateNeedsASecondLook() async throws {
        model.replies[german.tasks] = "[4] Petra | die Kartons bestellen | –"
        model.replies[german.sort] = "A"
        var tasks = try await summarize().tasks
        XCTAssertEqual(tasks.map(\.owner), ["Petra"])
        model.replies[german.sort] = "C"
        tasks = try await summarize().tasks
        XCTAssertEqual(tasks, [])
    }

    func testAFailedFollowUpDoesNotCostTheSummary() async throws {
        model.replies[german.decisions] = "[2] Der Umzug ins neue Büro ist am 4. Juli."
        model.fails = { [german] question, _ in question == german.sort || question == SummaryFollowUp.language("de").later }
        let summary = try await MeetingSummarizer(model: model, language: "de", pause: 0).summarize(lines)
        XCTAssertEqual(summary.decisions.count, 1)
    }

    func testPromisesAreRecognizedInEveryLanguage() {
        let promises: [(String, String)] = [("de", "Ja, ich ruf da morgen an."), ("en", "Fine, I’ll do the rota."), ("fr", "Je m’en occupe demain."), ("it", "Le ordino io entro venerdì, chiamerò lunedì."), ("es", "Vale, me encargo yo.")]
        let stories: [(String, String)] = [("de", "Ich habe das gestern schon gemacht."), ("de", "Das macht die Firma."), ("en", "She called them last week."), ("fr", "Le camion est arrivé."), ("es", "La puerta está abierta."),
                                           ("it", "E quando me le chiudi, Giorgio? Chiamerò io?"), ("de", "Soll ich das machen?")]
        for (language, text) in promises { XCTAssertTrue(SummaryFollowUp.language(language).soundsLikePromise(text), text) }
        for (language, text) in stories { XCTAssertFalse(SummaryFollowUp.language(language).soundsLikePromise(text), text) }
    }

    /// Sätze aus der unabhängigen Prüfung: Das Spätere handelt von etwas anderem oder sagt ausdrücklich, dass es dabei bleibt.
    func testUnrelatedRemarksDoNotCancelAnything() {
        func check(_ kind: MeetingSummarizer.Candidate.Kind, _ old: String, _ new: String, language: String = "de") -> Bool {
            let filler = Array(repeating: "Dazu gibt es nichts weiter.", count: 6)
            let talk: [MeetingSummarizer.Line] = ([old] + filler + [new] + filler).enumerated().map { .init(offset: Double($0.offset * 10), speaker: .others, text: $0.element) }
            let evidence = SummaryEvidence(talk, language: language, prompt: .language(language))
            let item = MeetingSummarizer.Candidate(kind: kind, line: 0, text: old), change = MeetingSummarizer.Candidate(kind: .decision, line: 7, text: new)
            return evidence.replaces(change, item) || evidence.cancels(change, item, SummaryFollowUp.language(language).cancelled) || evidence.isCorrectedLater(item)
        }
        XCTAssertFalse(check(.decision, "Der Testlauf mit den zwölf Pilotkunden startet am 18. Mai.", "Die Liste mit den zwölf Pilotkunden kommt bis zum 26. Februar."))
        XCTAssertFalse(check(.decision, "Das Budget für Berlin liegt bei 20.000 Euro.", "Das Budget für Hamburg liegt bei 30.000 Euro."))
        XCTAssertFalse(check(.keyPoint, "Der Umsatz lag im März bei 48.000 Euro.", "Der Umsatz lag im April bei 52.000 Euro."))
        XCTAssertFalse(check(.keyPoint, "Der Umsatz lag im März bei 48.000 Euro.", "Nicht nur der Druck, sondern auch der Versand kostet 300 Euro."))
        XCTAssertFalse(check(.decision, "Das Sommerfest ist am 4. Juli.", "Das Sommerfest wird nicht abgesagt."))
        XCTAssertFalse(check(.decision, "Das Sommerfest ist am 4. Juli.", "Die Band für das Sommerfest ist abgesagt."))
        XCTAssertFalse(check(.decision, "Das Sommerfest ist am 4. Juli.", "Die Sommerfestband ist abgesagt."))
        XCTAssertTrue(check(.decision, "Das Sommerfest ist am 4. Juli.", "Das Sommerfest wird abgesagt."))
        XCTAssertTrue(check(.task, "den Vertrag mit Trovanda abschließen", "Trovanda ist gestorben, wir nehmen die eingebaute Suche."))
        XCTAssertTrue(check(.decision, "Das Sommerfest ist am 4. Juli.", "Leider ist das Sommerfest abgesagt."))
        XCTAssertTrue(check(.decision, "Das Sommerfest ist am 4. Juli.", "Das Sommerfest ist am 18. Juli."))
        XCTAssertFalse(check(.keyPoint, "Revenue in March was 48,000 euros.", "Yes, that's correct, and shipping costs 300 euros.", language: "en"))
    }

    func testReversedStatementsAreNotProven() {
        func proven(_ text: String, in said: String) -> Bool {
            SummaryEvidence([.init(offset: 0, speaker: .others, text: said)], language: "de", prompt: german).prove(.init(kind: .keyPoint, line: 0, text: text)) != nil
        }
        XCTAssertFalse(proven("Der Umsatz ist um 6 Prozent gestiegen.", in: "Der Umsatz ist um 6 Prozent gefallen."))
        XCTAssertTrue(proven("Der Umsatz ist um 6 Prozent gestiegen.", in: "Der Umsatz ist um 6 Prozent gestiegen."))
        XCTAssertFalse(proven("Die Miete wird nicht erhöht.", in: "Die Miete wird erhöht, aber der Strom nicht."))
        XCTAssertTrue(proven("Die Miete wird nicht erhöht.", in: "Die Miete wird nicht erhöht."))
    }

    func testPromiseReplies() {
        XCTAssertEqual(MeetingSummarizer.parsePromise("den Bäcker fragen | bis Freitag\nnichts", line: 3)?.due, "bis Freitag")
        XCTAssertEqual(MeetingSummarizer.parsePromise("[5] den Bäcker fragen | –", line: 3)?.text, "den Bäcker fragen")
        for reply in ["nichts", "", "Andere: Ich frag den mal. | –", "– | –"] {
            XCTAssertNil(MeetingSummarizer.parsePromise(reply, line: 3), reply)
        }
    }

    func testALaterDecisionReplacesTheEarlierOne() {
        let talk: [MeetingSummarizer.Line] = (["Der Platz öffnet am 19. März, abgemacht.", "Gut.", "Dann die Preise.", "Die bleiben.", "Und der Kiosk?", "Der auch.", "Die Kabinen kommen später.",
                                               "Dann öffnet der Platz erst am 25. März.", "Schade.", "Ist so."]).enumerated().map { .init(offset: Double($0.offset * 10), speaker: .others, text: $0.element) }
        let evidence = SummaryEvidence(talk, language: "de", prompt: german)
        let old = MeetingSummarizer.Candidate(kind: .decision, line: 0, text: "Der Platz öffnet am 19. März.")
        XCTAssertEqual(evidence.laterMention(of: old).map { abs($0 - 7) <= 1 }, true)
        func replaces(_ text: String) -> Bool { evidence.replaces(.init(kind: .decision, line: 7, text: text), old) }
        XCTAssertTrue(replaces("Der Platz öffnet am 25. März."))
        XCTAssertTrue(replaces("Der Platz öffnet am 19. März nicht mehr."))
        XCTAssertFalse(replaces("Der Platz öffnet am 19. März."), "Noch einmal dasselbe ändert nichts.")
        XCTAssertFalse(replaces("Die Kabinen kommen am 25. März."), "Etwas anderes am selben Tag ändert nichts.")
        func cancels(_ text: String) -> Bool { evidence.cancels(.init(kind: .decision, line: 7, text: text), old, SummaryFollowUp.language("de").cancelled) }
        XCTAssertTrue(cancels("Die Eröffnung vom Platz wird abgesagt."))
        XCTAssertFalse(cancels("Die Feier wird abgesagt."), "An der Stelle ist von keiner Feier die Rede.")
        let promise = MeetingSummarizer.Candidate(kind: .task, line: 4, text: "die Frau Lorenz anrufen", due: "bis Donnerstag", isPromise: true)
        XCTAssertTrue(evidence.isPromised(.init(kind: .decision, line: 3, text: "Aylin ruft Frau Lorenz bis Donnerstag an."), by: promise))
        XCTAssertFalse(evidence.isPromised(.init(kind: .decision, line: 3, text: "Die Klinikwäsche wird doppelt kontrolliert."), by: promise))
    }

    func testEveryItemPointsToItsPlace() async throws {
        model.replies = [german.decisions: "[2] Der Umzug in das neue Büro ist am 4. Juli.", german.tasks: "[4] Petra | Kartons bestellen | bis Freitag\n[5] Ich | die Spedition anrufen | –",
                         german.keyPoints: "[6] Die Miete steigt auf 3.200 Euro im Monat."]
        let summary = try await summarize()
        XCTAssertEqual(summary.decisions, [.init(text: "Der Umzug in das neue Büro ist am 4. Juli.", offset: 10)])
        XCTAssertEqual(summary.tasks, [.init(text: "Kartons bestellen", offset: 30, owner: "Petra", due: "bis Freitag"),
                                       .init(text: "die Spedition anrufen", offset: 40, isYours: true)])
        XCTAssertEqual(summary.keyPoints, [.init(text: "Die Miete steigt auf 3.200 Euro im Monat.", offset: 50)])
    }

    func testInventedItemsAreDropped() async throws {
        model.replies = [german.decisions: "[14] Die Kantine öffnet ab dem 2. Juni schon um 7 Uhr.\n[3] Die Kantine öffnet ab dem 2. Juni schon um 7 Uhr.",
                         german.tasks: "[4] Klaus | Kartons bestellen | bis zum 12. März", german.keyPoints: "[6] Die Miete steigt auf 3.500 Euro im Monat.\nGern geschehen!"]
        let summary = try await summarize()
        XCTAssertEqual(summary.decisions, [])
        XCTAssertEqual(summary.keyPoints, [], "falsche Zahl")
        XCTAssertEqual(summary.tasks, [], "Name und Termin hat niemand genannt")
    }

    func testRejectedItemsAreDropped() async throws {
        model.replies = [german.decisions: "[2] Der Umzug in das neue Büro ist am 4. Juli.", german.keyPoints: "[6] Die Miete steigt auf 3.200 Euro im Monat."]
        model.verdict = { $0.contains("Umzug in das neue Büro ist") ? "B" : "A" }
        let summary = try await summarize()
        XCTAssertEqual(summary.decisions, [])
        XCTAssertEqual(summary.keyPoints.count, 1)
    }

    func testWhatWasTakenBackIsGone() async throws {
        model.replies = [german.decisions: "[2] Der Umzug in das neue Büro ist am 4. Juli.", german.corrections: "[8] Umzug am 4. Juli | Wir ziehen am 18. Juli um"]
        let summary = try await summarize()
        XCTAssertEqual(summary.decisions, [.init(text: "Wir ziehen am 18. Juli um", offset: 70)])
    }

    /// Das Modell schreibt den ganzen Satz ab, statt nur das Alte zu nennen.
    func testWhatWasTakenBackIsGoneInAnyWording() async throws {
        model.replies = [german.decisions: "[2] Der Umzug in das neue Büro ist am 4. Juli.",
                         german.corrections: "[8] Wir ziehen am 18. Juli um, nicht am 4. Juli | Wir ziehen am 18. Juli um"]
        let decisions = try await summarize().decisions
        XCTAssertEqual(decisions.map(\.text), ["Wir ziehen am 18. Juli um"])
    }

    func testACorrectedNumberIsGoneEvenIfTheModelMissesIt() async throws {
        let lines: [MeetingSummarizer.Line] = [
            .init(offset: 0, speaker: .others, text: "Letzte Woche, ich habe hier 68 Tonnen stehen, das wäre über Plan."),
            .init(offset: 10, speaker: .you, text: "Der Plan waren doch 64 Tonnen, oder?"),
            .init(offset: 20, speaker: .others, text: "Da war eine Schicht doppelt drin. Richtig sind 61 Tonnen, also drei unter Plan."),
            .init(offset: 30, speaker: .others, text: "Dafür haben wir 12 neue Kunden gewonnen."),
        ]
        model.replies = [german.keyPoints: """
        [1] Letzte Woche waren es 68 Tonnen, das ist über Plan.
        [3] Die tatsächliche Menge betrug 61 Tonnen, drei unter Plan.
        [4] Wir haben 12 neue Kunden gewonnen.
        """]
        let points = try await MeetingSummarizer(model: model, language: "de").summarize(lines).keyPoints
        XCTAssertEqual(points.map(\.offset), [20, 30])
    }

    /// „Drei Leute“ sind berichtigt, „drei Wochen“ nicht.
    func testACorrectionOnlyHitsWhatWasCounted() async throws {
        let lines: [MeetingSummarizer.Line] = [
            .init(offset: 0, speaker: .others, text: "Wir hatten in den letzten drei Wochen nur noch 90 Anfragen pro Woche."),
            .init(offset: 10, speaker: .others, text: "Die Bereitschaft teilen sich drei Leute."),
            .init(offset: 20, speaker: .others, text: "Das ist falsch, die Bereitschaft teilen sich sechs Leute."),
        ]
        model.replies = [german.keyPoints: "[1] In den letzten drei Wochen gab es 90 Anfragen pro Woche.\n[2] Die Bereitschaft teilen sich drei Leute.",
                         german.corrections: "[3] Die Bereitschaft teilen sich drei Leute | Die Bereitschaft teilen sich sechs Leute"]
        let points = try await MeetingSummarizer(model: model, language: "de").summarize(lines).keyPoints
        XCTAssertEqual(points.map(\.offset), [0])
    }

    func testKeyPointsCoverTheWholeMeeting() async throws {
        let letters = "abcdefghijklmnopqrstuvwxyz".map(String.init)
        let names: [String] = (0..<60).map { String(repeating: letters[$0 % 26], count: 4) + letters[$0 / 26] }
        let facts: [String] = names.indices.map { "\(names[$0]) braucht \(100 + $0) Kisten." }
        let lines = facts.indices.map { MeetingSummarizer.Line(offset: Double($0) * 30, speaker: .others, text: facts[$0]) }
        model.replies = [german.keyPoints: facts.indices.map { "[\($0 + 1)] \(facts[$0])" }.joined(separator: "\n")]
        let points = try await MeetingSummarizer(model: model, language: "de").summarize(lines).keyPoints
        XCTAssertEqual(points.count, 7)
        XCTAssertEqual(points.map(\.offset), points.map(\.offset).sorted())
        XCTAssertGreaterThanOrEqual(zip(points, points.dropFirst()).map { $1.offset - $0.offset }.min() ?? 0, 120)
    }

    func testAnUnspokenReasonIsCutOff() async throws {
        model.replies = [german.keyPoints: "[6] Die Miete steigt auf 3.200 Euro im Monat, da das Büro neu ist."]
        let points = try await summarize().keyPoints
        XCTAssertEqual(points.map(\.text), ["Die Miete steigt auf 3.200 Euro im Monat."])
    }

    func testADeadlineMakesATask() async throws {
        model.replies = [german.decisions: "[4] Petra bestellt die Kartons bis Freitag.", german.tasks: "[4] Petra | Kartons bestellen | bis Freitag"]
        let summary = try await summarize()
        XCTAssertEqual(summary.decisions, [])
        XCTAssertEqual(summary.tasks, [.init(text: "Kartons bestellen", offset: 30, owner: "Petra", due: "bis Freitag")], "nicht doppelt")
    }

    func testANameIsOnlyKeptIfItIsUnambiguous() async throws {
        var lines = lines
        lines[3].text = "Petra, du bestellst bitte die Kartons bis Freitag. Und Jonas hängt bis Montag den Plan auf."
        model.replies = [german.tasks: "[4] Petra | Kartons bestellen | bis Freitag\n[4] Jonas | Plan aufhängen | bis Montag"]
        let summary = try await MeetingSummarizer(model: model, language: "de").summarize(lines)
        XCTAssertEqual(summary.tasks.map(\.owner), [nil, nil])
    }

    func testTheUserGetsOnlyTheirOwnTasks() async throws {
        // Der Beitrag kommt von den anderen: „Ich“ ist dort jemand anderes.
        model.replies = [german.tasks: "[4] Ich | Kartons bestellen | bis Freitag"]
        let summary = try await summarize()
        XCTAssertEqual(summary.tasks, [.init(text: "Kartons bestellen", offset: 30, due: "bis Freitag")])
    }

    // MARK: Was der Wortvergleich nicht sieht

    private func proven(_ kind: MeetingSummarizer.Candidate.Kind, _ text: String, in said: String) -> Bool {
        let lines = [MeetingSummarizer.Line(offset: 0, speaker: .others, text: "Fangen wir an, es gibt viel zu besprechen."), .init(offset: 10, speaker: .others, text: said)]
        return SummaryEvidence(lines, language: "de", prompt: german).prove(.init(kind: kind, line: 1, text: text)) != nil
    }

    func testNegationsAndUnitsMustMatch() {
        XCTAssertTrue(proven(.keyPoint, "Die Miete wird erhöht.", in: "Die Miete wird zum Sommer erhöht."))
        XCTAssertFalse(proven(.keyPoint, "Die Miete wird nicht erhöht.", in: "Die Miete wird zum Sommer erhöht."))
        XCTAssertFalse(proven(.keyPoint, "Die Miete wird erhöht.", in: "Die Miete wird nicht erhöht."))
        XCTAssertTrue(proven(.keyPoint, "Die Miete wird nicht erhöht.", in: "Die Miete wird nicht erhöht."))
        XCTAssertTrue(proven(.decision, "Die Halle wird am Samstag, dem 20. März, gemacht.", in: "Die Halle wird nicht am 13. gemacht, sondern eine Woche später, am Samstag, dem 20. März."))
        XCTAssertTrue(proven(.keyPoint, "Der Umsatz liegt bei 2 Millionen Euro.", in: "Der Umsatz liegt bei 2 Millionen Euro."))
        XCTAssertFalse(proven(.keyPoint, "Der Umsatz liegt bei 2 Milliarden Euro.", in: "Der Umsatz liegt bei 2 Millionen Euro."))
        XCTAssertFalse(proven(.keyPoint, "Der Umsatz steigt um 6 Euro.", in: "Der Umsatz steigt um 6 Prozent."))
    }

    /// Namen erkennt das System nur, wenn seine Sprachdaten auf dem Mac liegen; auf dem Testrechner von GitHub fehlen sie.
    func testNamesMustMatch() throws {
        let text = "Frau Weber schickt das Angebot an den Kunden."
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = text
        tagger.setLanguage(.german, range: text.startIndex..<text.endIndex)
        let tag = text.range(of: "Weber").flatMap { tagger.tag(at: $0.lowerBound, unit: .word, scheme: .nameType).0 }
        try XCTSkipUnless(tag == .personalName, "Die Sprachdaten für Namen fehlen auf diesem Mac.")
        XCTAssertFalse(proven(.decision, "Frau Weber schickt das Angebot an den Kunden.", in: "Das Angebot an den Kunden schickt Frau Schulz."))
    }

    func testTheTimeIsWhereItWasSaid() {
        let lines: [MeetingSummarizer.Line] = [.init(offset: 0, speaker: .others, text: "Guten Morgen zusammen."), .init(offset: 42, speaker: .others, text: "Schick bitte das Angebot an Meyer."),
                                               .init(offset: 50, speaker: .others, text: "Und danach das Angebot an Schulz.")]
        let evidence = SummaryEvidence(lines, language: "de", prompt: german)
        XCTAssertEqual(evidence.prove(.init(kind: .task, line: 2, text: "Angebot an Meyer schicken"))?.line, 1)
        XCTAssertEqual(evidence.prove(.init(kind: .task, line: 2, text: "Angebot an Schulz schicken"))?.line, 2)
        XCTAssertFalse(evidence.isDuplicate(.init(kind: .task, line: 1, text: "Angebot an Meyer schicken"), .init(kind: .task, line: 2, text: "Angebot an Schulz schicken")))
        XCTAssertTrue(evidence.isDuplicate(.init(kind: .task, line: 1, text: "das Angebot an Meyer schicken"), .init(kind: .task, line: 1, text: "Angebot an Meyer schicken")))
    }

    func testOnlyASingleLetterIsAnAnswer() async throws {
        for (verdict, isKept) in [("A", true), ("A.", true), ("B", false), ("Antwort: B", false), ("Als Sprachmodell kann ich das nicht beurteilen.", false)] {
            model.replies = [german.decisions: "[2] Der Umzug in das neue Büro ist am 4. Juli."]
            model.verdict = { _ in verdict }
            let decisions = try await summarize().decisions
            XCTAssertEqual(!decisions.isEmpty, isKept, verdict)
        }
    }

    // MARK: Wenn das Modell ausfällt

    func testAFailedQuestionIsAskedAgain() async throws {
        model.replies = [german.keyPoints: "[6] Die Miete steigt auf 3.200 Euro im Monat."]
        var failures = 2
        model.fails = { _, _ in
            failures -= 1
            return failures >= 0
        }
        var summarizer = MeetingSummarizer(model: model, language: "de")
        summarizer.pause = 0
        let summary = try await summarizer.summarize(lines)
        XCTAssertEqual(summary.keyPoints.count, 1)
        XCTAssertNil(summary.gaps)
    }

    func testOneUnreadableSectionDoesNotCostTheRest() async throws {
        let filler = String(repeating: "Dazu gibt es noch einiges zu sagen. ", count: 25)
        let long = (0..<20).map { MeetingSummarizer.Line(offset: Double($0) * 60, speaker: .others, text: "\(filler) Halle\($0) kostet \(1_000 + $0) Euro.") }
        model.fails = { _, text in text.contains("kostet 1000 Euro") }
        var summarizer = MeetingSummarizer(model: model, language: "de")
        summarizer.pause = 0
        let summary = try await summarizer.summarize(long)
        XCTAssertEqual(summary.gaps, [0])
        XCTAssertEqual(summary.note, "Nicht ausgewertet: die Abschnitte ab 0:00")
        model.fails = { _, _ in true }
        do {
            _ = try await summarizer.summarize(long)
            XCTFail("ohne jede Antwort ist das keine Zusammenfassung")
        } catch {}
    }

    func testAnUnfinishedMeetingIsPickedUpAtTheNextStart() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("steno-summary-\(UUID().uuidString)")
        let name = "steno-summary-\(UUID().uuidString)", defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer {
            try? FileManager.default.removeItem(at: folder)
            defaults.removePersistentDomain(forName: name)
        }
        try MeetingStore.write(meeting(), to: folder)
        model.replies = [german.keyPoints: "[6] Die Miete steigt auf 3.200 Euro im Monat."]
        defaults.set([folder.path, "/nirgendwo"], forKey: "openSummaries")
        let summaries = MeetingSummaries(model: model, open: defaults)
        summaries.resume()
        wait(for: summaries, folder)
        XCTAssertEqual(MeetingStore.read(folder)?.summary?.keyPoints.count, 1)
        XCTAssertEqual(defaults.stringArray(forKey: "openSummaries"), [])
    }

    func testWhatSomebodyWroteIntoTheProtocolStays() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("steno-summary-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try MeetingStore.write(meeting(), to: folder)
        let path = folder.appendingPathComponent(MeetingFile.markdownName)
        let edited = try String(contentsOf: path, encoding: .utf8).replacingOccurrences(of: "## Mitschrift", with: "Raum 204 war zu klein.\n\n## Mitschrift") + "\nNachtrag: Schlüssel holen.\n"
        try edited.write(to: path, atomically: true, encoding: .utf8)
        model.replies = [german.keyPoints: "[6] Die Miete steigt auf 3.200 Euro im Monat."]
        let summaries = MeetingSummaries(model: model)
        summaries.add(folder)
        wait(for: summaries, folder)
        let text = try String(contentsOf: path, encoding: .utf8)
        XCTAssertTrue(text.contains("Raum 204 war zu klein.") && text.hasSuffix("Nachtrag: Schlüssel holen.\n"), text)
        XCTAssertTrue(text.contains("- 0:50 Die Miete steigt auf 3.200 Euro im Monat."), text)
        XCTAssertEqual(text.components(separatedBy: "## Mitschrift").count, 2)
    }

    func testSwitchedOffNothingIsSummarized() {
        let summaries = MeetingSummaries(model: model, isOn: { false }), folder = URL(fileURLWithPath: "/nirgendwo")
        summaries.add(folder)
        XCTAssertFalse(summaries.isAvailable)
        XCTAssertNil(summaries.status(of: folder))
    }

    func testAProtocolInAnotherEncodingIsLeftAlone() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("steno-summary-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try MeetingStore.write(meeting(), to: folder)
        let path = folder.appendingPathComponent(MeetingFile.markdownName)
        let edited = try XCTUnwrap("Nachtrag: Schlüssel für Köln holen.\n".data(using: .windowsCP1252))
        try edited.write(to: path)
        model.replies = [german.keyPoints: "[6] Die Miete steigt auf 3.200 Euro im Monat."]
        let summaries = MeetingSummaries(model: model)
        summaries.add(folder)
        wait(for: summaries, folder)
        XCTAssertEqual(try Data(contentsOf: path), edited)
        XCTAssertEqual(MeetingStore.read(folder)?.summary?.keyPoints.count, 1)
    }

    /// Steno wird mitten im Meeting beendet: Beim nächsten Start geht es weiter.
    func testAMeetingCutShortIsSummarizedLater() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("steno-summary-\(UUID().uuidString)")
        let name = "steno-test-\(UUID().uuidString)", defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { try? FileManager.default.removeItem(at: folder); defaults.removePersistentDomain(forName: name) }
        MeetingSummaries(model: model, open: defaults).postpone(folder)
        try MeetingStore.write(meeting(), to: folder)
        model.replies = [german.keyPoints: "[6] Die Miete steigt auf 3.200 Euro im Monat."]
        let summaries = MeetingSummaries(model: model, open: defaults)
        summaries.resume()
        wait(for: summaries, folder)
        XCTAssertEqual(MeetingStore.read(folder)?.summary?.keyPoints.count, 1)
    }

    func testLongMeetingsAreReadInSections() {
        let long = (0..<460).map { MeetingSummarizer.Line(offset: Double($0) * 12, speaker: .others, text: String(repeating: "Wort ", count: 24)) }
        let windows = MeetingSummarizer.windows(long)
        XCTAssertEqual(windows.first?.lowerBound, 0)
        XCTAssertEqual(windows.last?.upperBound, long.count)
        for (a, b) in zip(windows, windows.dropFirst()) {
            XCTAssertLessThanOrEqual(b.lowerBound, a.upperBound, "nichts ausgelassen")
            XCTAssertGreaterThan(b.lowerBound, a.lowerBound)
        }
        XCTAssertTrue(windows.allSatisfy { $0.reduce(0) { $0 + long[$1].text.count } <= MeetingSummarizer.windowLength })
        XCTAssertEqual(MeetingSummarizer.windows([]), [])
        XCTAssertEqual(MeetingSummarizer.windows([.init(offset: 0, speaker: .you, text: String(repeating: "a", count: 9_000))]), [0..<1])
    }

    func testNumbersAreComparedByValue() {
        XCTAssertEqual(SummaryEvidence.numbers("1.4 percent, 18.500 Euro, 9:30 Uhr", [:]), ["1.4", "18500", "9:30"])
        XCTAssertEqual(SummaryEvidence.numbers("1,4 Prozent und 18,500 pounds", [:]), ["1.4", "18500"])
    }

    // MARK: Ablage

    private func meeting() -> MeetingFile {
        MeetingFile(info: MeetingInfo(title: "Umzug", startedAt: Date(timeIntervalSince1970: 1_790_000_000), duration: 80, sources: [.microphone]),
                    entries: lines.map { MeetingEntry(offset: $0.offset, kind: .speech($0.speaker, $0.text)) })
    }

    func testSummaryIsOnTopOfTheProtocol() throws {
        var file = meeting()
        file.summary = MeetingSummary(keyPoints: [.init(text: "Die Miete steigt.", offset: 50)], decisions: [.init(text: "Umzug am 18. Juli.", offset: 70)],
                                      tasks: [.init(text: "Kartons bestellen", offset: 30, owner: "Petra", due: "bis Freitag"), .init(text: "die Spedition anrufen", offset: 40, isYours: true),
                                              .init(text: "die Miete prüfen", offset: 50)])
        let text = MeetingMarkdown.render(file, locale: Locale(identifier: "de_DE"))
        let top = try XCTUnwrap(text.components(separatedBy: "## Mitschrift").first)
        XCTAssertTrue(top.hasSuffix("""
            ## Zusammenfassung

            Automatisch erstellt. Es gilt, was in der Mitschrift steht.

            ### Kernaussagen

            - 0:50 Die Miete steigt.

            ### Entscheidungen

            - 1:10 Umzug am 18. Juli.

            ### Aufgaben aus dem Gespräch

            - [ ] 0:30 Petra: Kartons bestellen – bis Freitag
            - [ ] 0:40 Du: die Spedition anrufen
            - [ ] 0:50 Die Miete prüfen


            """), top)
        file.summary = MeetingSummary()
        XCTAssertFalse(MeetingMarkdown.render(file).contains("Zusammenfassung"))
    }

    func testMeetingsFromBeforeStillLoad() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("steno-summary-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = meeting()
        try MeetingStore.write(file, to: folder)
        let json = try String(contentsOf: folder.appendingPathComponent(MeetingFile.fileName), encoding: .utf8)
        XCTAssertFalse(json.contains("summary"), "ohne Zusammenfassung bleibt die Datei, wie sie war")
        XCTAssertEqual(MeetingStore.read(folder), file)
    }

    private func wait(for summaries: MeetingSummaries, _ folder: URL) {
        let deadline = Date.now.addingTimeInterval(5)
        while ![nil, .failed].contains(summaries.status(of: folder)), Date.now < deadline { RunLoop.main.run(until: .now.addingTimeInterval(0.01)) }
    }

    func testSummaryIsFiledWithTheMeeting() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("steno-summary-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        var file = meeting()
        file.entries.append(MeetingEntry(offset: 45, kind: .task("Spedition anrufen")))
        try MeetingStore.write(file, to: folder)
        model.replies = [german.tasks: "[4] Petra | Kartons bestellen | bis Freitag\n[5] Ich | die Spedition anrufen | –"]
        let summaries = MeetingSummaries(model: model)
        var done = 0
        summaries.onDone = { done += 1 }
        summaries.add(folder)
        XCTAssertEqual(summaries.status(of: folder), .waiting)
        wait(for: summaries, folder)
        XCTAssertNil(summaries.status(of: folder))
        XCTAssertEqual(done, 1)
        XCTAssertEqual(MeetingStore.read(folder)?.summary?.tasks.map(\.text), ["Kartons bestellen"], "Selbst Notiertes steht nicht doppelt da")
        XCTAssertEqual(MeetingStore.read(folder)?.entries, file.entries)
    }

    func testATrashedMeetingStaysAway() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("steno-summary-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try MeetingStore.write(meeting(), to: folder)
        model.replies = [german.keyPoints: "[6] Die Miete steigt auf 3.200 Euro im Monat."]
        model.verdict = { _ in
            try? FileManager.default.removeItem(at: folder)
            return "A"
        }
        let summaries = MeetingSummaries(model: model)
        summaries.add(folder)
        wait(for: summaries, folder)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    func testWithoutAModelNothingHappens() {
        let folder = URL(fileURLWithPath: "/nirgendwo")
        let summaries = MeetingSummaries(model: nil)
        summaries.add(folder)
        XCTAssertFalse(summaries.isAvailable)
        XCTAssertNil(summaries.status(of: folder))
        model.isReady = false
        let off = MeetingSummaries(model: model)
        off.add(folder)
        XCTAssertNil(off.status(of: folder))
    }
}
