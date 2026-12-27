import XCTest
@testable import Steno

final class LiveTextTests: XCTestCase {
    /// Jedes Zeichen gleich breit, damit die Plätze nicht von der Schrift abhängen.
    private func layout(_ text: LiveText, after previous: LiveTextLayout = LiveTextLayout(), width: CGFloat = 12) -> LiveTextLayout {
        LiveTextLayout(LiveTextLayout.words(of: text), after: previous, width: width, measure: { CGFloat($0.count) })
    }

    private func words(_ count: Int) -> LiveText { LiveText(confirmed: (0..<count).map { String(format: "%04d", $0) }.joined(separator: " ")) }

    func testWordsStandInOneRow() {
        let row = layout(LiveText(confirmed: "eins zwei", tentative: "drei"), width: 20)
        XCTAssertEqual(row.places.map(\.x), [0, 5, 10])
        XCTAssertEqual(row.scroll, 0)
        XCTAssertFalse(row.runs)
    }

    func testTheLastWordsStayInView() {
        let row = layout(LiveText(confirmed: "eins zwei drei vier"))
        XCTAssertEqual(row.scroll, 19 - 12)
        XCTAssertTrue(row.runs)
        XCTAssertEqual(layout(LiveText(confirmed: "eins zwei zw")).scroll, 0, "genau passend: nichts läuft hinaus")
        XCTAssertEqual(layout(LiveText(confirmed: "am Donaudampfschiff")).scroll, 19 - 12, "von einem langen Wort das Ende")
    }

    func testEmptyText() {
        XCTAssertTrue(layout(LiveText()).places.isEmpty)
        XCTAssertTrue(layout(LiveText(confirmed: " \n", tentative: "  ")).places.isEmpty)
        XCTAssertEqual(layout(LiveText(), after: layout(words(9))).scroll, 0)
        XCTAssertTrue(layout(LiveText()).nearby.isEmpty)
    }

    /// Beim Mitlesen darf kein Wort seinen Platz wechseln, nur weil dahinter etwas dazukommt.
    func testAddingWordsNeverMovesEarlierOnes() {
        let words = "Kannst du mir bis Freitag die überarbeitete Präsentation schicken und danach noch kurz anrufen".split(separator: " ")
        var before = LiveTextLayout()
        for count in 1...words.count {
            let now = layout(LiveText(confirmed: words.prefix(count).joined(separator: " ")), after: before, width: 24)
            XCTAssertTrue(now.places.starts(with: before.places))
            XCTAssertGreaterThanOrEqual(now.scroll, before.scroll)
            before = now
        }
    }

    /// Whisper berichtigt oft noch Wörter, die links schon hinausgelaufen sind.
    func testACorrectionOutOfSightMovesNothing() {
        let before = layout(LiveText(confirmed: "ja also wir treffen uns morgen um zehn"))
        let after = layout(LiveText(confirmed: "jawohl, also wir treffen uns morgen um zehn"), after: before)
        XCTAssertEqual(after.scroll, before.scroll)
        XCTAssertEqual(after.places.suffix(3).map(\.x), before.places.suffix(3).map(\.x))
        XCTAssertNotEqual(after.places[0].x, before.places[0].x)
        XCTAssertEqual(layout(LiveText(confirmed: "jawohl,"), after: after).places[0].x, layout(LiveText(confirmed: "jawohl,"), after: after).scroll,
                       "bleibt nur der Anfang übrig, steht er links")
    }

    /// Fällt vorn ein Wort weg oder kommt eins dazu, tragen alle folgenden eine andere Nummer. Zu sehen sein darf davon nichts.
    func testWordsAddedOrDroppedOutOfSightMoveNothing() {
        let all = (0..<30).map { String(format: "%04d", $0) }
        let before = layout(LiveText(confirmed: all.joined(separator: " ")), width: 40)
        func check(_ name: String, _ change: (inout [String]) -> Void, line: UInt = #line) {
            var words = all
            change(&words)
            let after = layout(LiveText(confirmed: words.joined(separator: " ")), after: before, width: 40)
            XCTAssertEqual(after.scroll, before.scroll, name, line: line)
            for text in all.suffix(7) {
                let old = before.places.first { $0.word.text == text }!, new = after.places.first { $0.word.text == text }!
                XCTAssertEqual(new.x, old.x, "\(name): \(text)", line: line)
                XCTAssertEqual(new.id, old.id, "\(name): \(text) bleibt dieselbe Ansicht", line: line)
            }
            XCTAssertEqual(Set(after.places.map(\.id)).count, after.places.count, name, line: line)
        }
        check("eins dazu") { $0.insert("neu", at: 3) }
        check("eins weg") { $0.remove(at: 3) }
        check("drei weg") { $0.removeSubrange(2..<5) }
        check("zehn dazu") { $0.insert(contentsOf: (0..<10).map { "neu\($0)" }, at: 3) }
        check("das Wort am Rand wird länger") { $0[22] = "berichtigt" }
        check("dazu und kurz vor dem Rand berichtigt") { $0.insert("neu", at: 3); $0[20] = "berichtigt" }
    }

    /// Solange noch nichts hinausgelaufen ist, muss auch ein vorn eingefügtes Wort zu lesen sein.
    func testAWordAddedInFrontOfAShortRowIsVisible() {
        let before = layout(LiveText(confirmed: "du mir bis"), width: 40)
        let after = layout(LiveText(confirmed: "Kannst du mir bis"), after: before, width: 40)
        XCTAssertEqual(after.places.map(\.x), [0, 7, 10, 14])
        XCTAssertEqual(after.scroll, 0)
    }

    func testConfirmingAWordKeepsItsPlace() {
        let open = layout(LiveText(confirmed: "eins", tentative: "zwei drei"))
        let sure = layout(LiveText(confirmed: "eins zwei", tentative: "drei"), after: open)
        XCTAssertEqual(open.places.map(\.x), sure.places.map(\.x))
        XCTAssertEqual(open.places.map(\.id), sure.places.map(\.id))
        XCTAssertEqual(open.places.map(\.word.confirmed), [true, false, false])
        XCTAssertEqual(sure.places.map(\.word.confirmed), [true, true, false])
    }

    /// Eine kurze Berichtigung lässt die Zeile nicht zurücklaufen, eine lange nicht ins Leere zeigen.
    func testScrolling() {
        let long = layout(words(9), width: 20)
        XCTAssertEqual(long.scroll, 44 - 20)
        XCTAssertEqual(layout(words(8), after: long, width: 20).scroll, long.scroll, "ein Wort weniger: stehen bleiben")
        XCTAssertEqual(layout(words(5), after: long, width: 20).scroll, 24 - 20, "viel weniger: nachrücken")
        XCTAssertEqual(layout(words(9), after: long, width: 14).scroll, 44 - 14, "weniger Platz: das Ende bleibt zu sehen")
    }

    /// Auch nach einer halben Stunde zeichnet die Anzeige nur, was in ihrer Nähe ist.
    func testOnlyNearbyWordsAreDrawn() {
        let row = layout(words(5_000), width: 20)
        XCTAssertLessThan(row.nearby.count, 12)
        XCTAssertEqual(row.nearby.last, row.places.last)
        XCTAssertLessThanOrEqual(row.nearby.first!.x, row.scroll)
    }

    func testPunctuationStaysWithTheWordBefore() {
        XCTAssertEqual(LiveTextLayout.words(of: LiveText(confirmed: "Hallo", tentative: ", wie geht’s")).map(\.text), ["Hallo,", "wie", "geht’s"])
        XCTAssertEqual(LiveTextLayout.words(of: LiveText(confirmed: "Hallo", tentative: "– na")).map(\.text), ["Hallo", "–", "na"])
        XCTAssertEqual(LiveTextLayout.words(of: LiveText(tentative: "… ja")).map(\.text), ["…", "ja"])
    }

    // MARK: Nachlaufen

    func testWordsAppearOneByOneAndCatchUp() {
        var flow = LiveTextFlow()
        flow.aim(at: LiveText(tentative: "eins zwei drei"))
        XCTAssertTrue(flow.visible.isEmpty)
        flow.step()
        XCTAssertEqual(flow.visible.map(\.text), ["eins"])
        flow.step(); flow.step()
        XCTAssertFalse(flow.isBehind)
        flow.step()
        XCTAssertEqual(flow.shown, 3)

        flow.aim(at: LiveText(confirmed: Array(repeating: "wort", count: 200).joined(separator: " ")))
        var steps = 0
        while flow.isBehind, steps < 1000 { flow.step(); steps += 1 }
        XCTAssertLessThan(steps, 40, "auch ein großer Rückstand ist in unter zwei Sekunden aufgeholt")
    }

    func testCorrectionsReplaceWhatIsAlreadyShown() {
        var flow = LiveTextFlow()
        flow.aim(at: LiveText(tentative: "Kannst du mia bis"))
        flow.finish()
        flow.aim(at: LiveText(confirmed: "Kannst du mir", tentative: "bis Freitag"))
        XCTAssertEqual(flow.visible.map(\.text), ["Kannst", "du", "mir", "bis"], "berichtigt, das Neue kommt erst mit dem nächsten Schritt")
        flow.aim(at: LiveText(confirmed: "Kannst du"))
        XCTAssertEqual(flow.visible.count, 2)
        XCTAssertFalse(flow.isBehind)
        flow.aim(at: LiveText(confirmed: "Kannst du", tentative: "mir bis Freitag"))
        XCTAssertEqual(flow.visible.count, 4, "kurz zurückgezogene Wörter laufen nicht noch einmal ein")
    }

    func testAWordAddedEarlierDoesNotHideTheLastOne() {
        var flow = LiveTextFlow()
        flow.aim(at: LiveText(confirmed: "wir treffen uns morgen um zehn"))
        flow.finish()
        flow.aim(at: LiveText(confirmed: "ja wir treffen uns morgen um zehn", tentative: "Uhr"))
        XCTAssertEqual(flow.visible.last?.text, "zehn")
        flow.aim(at: LiveText(confirmed: "treffen uns morgen um zehn", tentative: "Uhr dann"))
        XCTAssertEqual(flow.visible.last?.text, "zehn", "nach dem Streichen drängt nichts Neues herein")
    }

    /// Gleicht ein Satz dem vorigen, darf eine Berichtigung im letzten nicht zum vorigen zurückspringen.
    func testARepeatedPatternIsNotMistakenForAnEarlierOne() {
        let list = "wir lagen im ersten Jahr bei zwei Komma vier Millionen und dann bei fünf Komma drei Millionen "
            + "und dann bei sechs Komma acht Millionen"
        for changed in ["und dann schließlich bei sechs", "und bei sechs"] {
            var flow = LiveTextFlow()
            flow.aim(at: LiveText(confirmed: list))
            flow.finish()
            let before = layout(LiveText(confirmed: list), width: 40), count = flow.shown
            let text = LiveText(confirmed: list.replacingOccurrences(of: "und dann bei sechs", with: changed))
            flow.aim(at: text)
            XCTAssertGreaterThanOrEqual(flow.shown, count - 1, changed)
            XCTAssertEqual(flow.visible.last?.text, "Millionen", changed)
            let after = layout(text, after: before, width: 40)
            XCTAssertLessThan(abs(after.scroll - before.scroll), 14, changed)
        }
    }

    // MARK: Modell

    private func long(_ count: Int) -> LiveText { LiveText(confirmed: Array(repeating: "Präsentation", count: count).joined(separator: " ")) }

    private func settle(_ model: OverlayModel, words: Int) {
        let end = Date(timeIntervalSinceNow: 3)
        while model.layout.places.count < words, .now < end {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        }
    }

    func testTheRowStaysOpenDuringARecordingAndStartsOver() {
        let model = OverlayModel()
        model.geometry.bubble = true
        model.beginRecording(since: .now)
        model.state = .recording(handsFree: false)
        XCTAssertFalse(model.showsText)
        let compact = model.size
        model.liveText = long(40)
        settle(model, words: 40)
        XCTAssertTrue(model.showsText)
        XCTAssertTrue(model.layout.runs)
        XCTAssertGreaterThan(model.size.width, compact.width)
        XCTAssertEqual(model.size.height, compact.height, "eine Zeile bleibt eine Zeile")
        let open = model.size
        model.liveText = LiveText()
        XCTAssertEqual(model.size, open, "alles zurückgezogen: Die Fläche bleibt stehen")

        model.stopClock()
        XCTAssertNotNil(model.stoppedAt)
        model.beginRecording(since: .now)
        XCTAssertTrue(model.liveText.isEmpty)
        XCTAssertTrue(model.layout.places.isEmpty)
        XCTAssertFalse(model.hasText)
        XCTAssertEqual(model.size, compact)
        XCTAssertNil(model.stoppedAt)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))
        XCTAssertTrue(model.layout.places.isEmpty, "vom vorigen Diktat läuft nichts nach")
    }

    /// „⌥ beendet“ und das Zeichen fürs Abschicken nehmen dem Text Platz. Das Ende bleibt trotzdem zu sehen.
    func testTheTextMakesRoomForHints() {
        let model = OverlayModel()
        model.geometry.bubble = true
        model.state = .recording(handsFree: false)
        model.liveText = long(20)
        settle(model, words: 20)
        func gap() -> CGFloat { model.layout.places.last.map { $0.x + $0.width - model.layout.scroll - model.layout.width } ?? .infinity }
        let wide = model.layout.width
        model.state = .recording(handsFree: true)
        let narrow = model.layout.width
        XCTAssertLessThan(narrow, wide)
        XCTAssertEqual(gap(), 0, accuracy: 0.5)
        model.willSend = true
        XCTAssertLessThan(model.layout.width, narrow)
        XCTAssertEqual(gap(), 0, accuracy: 0.5)
        let before = model.layout
        model.state = .working
        XCTAssertEqual(model.layout, before, "beim Umwandeln verrutscht nichts mehr")
    }

    /// Dunkel an der Notch hat die Zeile die ganze Breite. Wird daraus beim Umwandeln eine Blase, muss sie schmaler werden,
    /// sonst schöbe sie Zeichen und Uhr hinaus.
    func testTheRowFitsWhenTheDisplayMovesWhileConverting() {
        let model = OverlayModel()
        model.state = .recording(handsFree: false)
        model.liveText = long(20)
        settle(model, words: 20)
        model.state = .working
        let wide = model.layout.width
        model.geometry.bubble = true
        XCTAssertLessThan(model.layout.width, wide)
        XCTAssertEqual(model.layout.width, model.geometry.textWidth(for: .working))
        let narrow = model.layout
        model.geometry.bubble = false
        XCTAssertEqual(model.layout, narrow, "wieder mehr Platz: der Text bleibt trotzdem stehen")
    }

    func testWithoutLiveTextTheDisplayStaysCompact() {
        let model = OverlayModel()
        model.beginRecording(since: .now)
        model.state = .recording(handsFree: false)
        XCTAssertEqual(model.size, model.geometry.size(for: .recording(handsFree: false)))
        XCTAssertLessThan(model.size.height, model.geometry.size(for: .recording(handsFree: false), text: true).height)
    }

    func testQuietVoicesShowAndRoomNoiseDoesNot() {
        let model = OverlayModel()
        model.push(level: 0.005)
        XCTAssertEqual(model.levels.last, 0)
        model.push(level: 0.05)
        XCTAssertGreaterThan(model.levels.last ?? 0, 0.1)
        model.push(level: 4)
        XCTAssertEqual(model.levels.last ?? 0, 1, accuracy: 0.001)
    }
}

final class BubblePlacementTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 80, width: 1440, height: 800)
    private let bubble = CGRect(x: 488, y: 100, width: 464, height: 122)

    private func lift(_ field: CGRect, caret: CGRect? = nil) -> CGFloat {
        BubblePlacement.lift(for: bubble, avoiding: .init(field: field, caret: caret), in: screen)
    }

    func testStaysWhereNothingIsInTheWay() {
        XCTAssertEqual(BubblePlacement.lift(for: bubble, avoiding: nil, in: screen), 0)
        XCTAssertEqual(lift(CGRect(x: 300, y: 600, width: 800, height: 40)), 0)
        XCTAssertEqual(lift(CGRect(x: 0, y: 100, width: 300, height: 60)), 0, "links daneben")
    }

    func testRisesAboveAChatField() {
        let field = CGRect(x: 400, y: 110, width: 700, height: 60)
        let lift = lift(field)
        XCTAssertEqual(bubble.minY + lift, field.maxY + BubblePlacement.gap)
        XCTAssertFalse(bubble.offsetBy(dx: 0, dy: lift).intersects(field))
    }

    func testInALargeDocumentOnlyTheCaretCounts() {
        let page = CGRect(x: 200, y: 80, width: 1000, height: 780)
        XCTAssertEqual(lift(page), 0, "Cursor unbekannt: stehen bleiben")
        XCTAssertEqual(lift(page, caret: CGRect(x: 600, y: 700, width: 2, height: 18)), 0)
        let low = CGRect(x: 600, y: 150, width: 2, height: 18)
        XCTAssertEqual(bubble.minY + lift(page, caret: low), low.maxY + BubblePlacement.gap)
    }

    func testStaysWhenThereIsNoRoomAbove() {
        let flat = CGRect(x: 0, y: 80, width: 1440, height: 220)
        XCTAssertEqual(BubblePlacement.lift(for: bubble, avoiding: .init(field: CGRect(x: 400, y: 100, width: 700, height: 70)), in: flat), 0)
    }

    func testOnlyTextFieldsCount() {
        XCTAssertTrue(FieldLocator.takesText(role: "AXTextArea", editable: false))
        XCTAssertTrue(FieldLocator.takesText(role: "AXGroup", editable: true), "Editor im Browser")
        XCTAssertFalse(FieldLocator.takesText(role: "AXGroup", editable: false))
        XCTAssertFalse(FieldLocator.takesText(role: "AXButton", editable: true))
        XCTAssertFalse(FieldLocator.takesText(role: "AXSlider", editable: true))
    }

    func testFlipToScreenCoordinates() {
        XCTAssertEqual(FieldLocator.flip(CGRect(x: 10, y: 700, width: 300, height: 40), top: 900), CGRect(x: 10, y: 160, width: 300, height: 40))
    }

    func testRecordingFitsTheWindow() {
        var geometry = NotchGeometry(nil)
        for bubble in [false, true] {
            geometry.bubble = bubble
            XCTAssertLessThanOrEqual(geometry.largestRecording.height + NotchOverlay.bubbleInset, 240)
            XCTAssertLessThanOrEqual(geometry.largestRecording.width, 700)
        }
        geometry.bubble = false
        geometry.hasNotch = true
        geometry.barHeight = 38  // die höchste Leiste eines MacBooks
        geometry.hanging = true
        XCTAssertLessThanOrEqual(geometry.barHeight + NotchGeometry.gap + geometry.largestRecording.height, 240)
    }
}
