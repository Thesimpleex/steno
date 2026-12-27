import AppKit
import XCTest
@testable import Steno

/// Die Blase mit unsichtbarem Fenster, erfundener Auskunft, wo geschrieben wird, und festem Bildschirm. Gewartet wird auf
/// den Zustand, nicht auf die Uhr: Ein ausgelasteter Mac braucht für 0,1 s auch einmal eine ganze.
final class NotchOverlayTests: XCTestCase {
    private var place: FieldLocator.Place?
    private var screen: NSScreen!
    /// Hält die Auskunft zurück, bis der Test sie über `answer` gibt.
    private var holds = false
    private var answer: ((FieldLocator.Place?) -> Void)?

    override func setUpWithError() throws {
        screen = try XCTUnwrap(NSScreen.screens.first, "kein Bildschirm")
    }

    private func makeOverlay() -> NotchOverlay {
        let overlay = NotchOverlay(locate: { [unowned self] done in
            if self.holds { return self.answer = done }
            let answer = self.place
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { done(answer) }
        }, opacity: 0, activeScreen: { [unowned self] in self.screen })
        overlay.style = .bubble
        addTeardownBlock { overlay.endMeeting(); overlay.hide(); overlay.panel.orderOut(nil) }
        return overlay
    }

    private func wait(_ seconds: Double) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }

    private func wait(for what: String, line: UInt = #line, _ reached: () -> Bool) {
        let deadline = Date(timeIntervalSinceNow: 15)
        while !reached(), Date.now < deadline { wait(0.01) }
        XCTAssertTrue(reached(), what, line: line)
    }

    /// Wo die Blase zur Ruhe kommt. Ein Gleiten dauert 0,25 s.
    private func restingPlace(_ overlay: NotchOverlay) -> CGFloat {
        var place = overlay.panel.frame.minY, since = Date.now
        while Date.now.timeIntervalSince(since) < 0.4 {
            wait(0.02)
            if overlay.panel.frame.minY != place { (place, since) = (overlay.panel.frame.minY, .now) }
        }
        return place
    }

    private func expect(_ overlay: NotchOverlay, at place: CGFloat, line: UInt = #line) {
        wait(for: "steht bei \(overlay.panel.frame.minY) statt \(place)", line: line) { abs(overlay.panel.frame.minY - place) < 0.5 }
        XCTAssertEqual(restingPlace(overlay), place, accuracy: 0.5, "und bleibt dort", line: line)
    }

    /// Der gewohnte Platz über dem Dock.
    private func home(on screen: NSScreen) -> CGFloat { screen.visibleFrame.minY + 4 }

    /// Ein kleines Feld genau dort, wo die Blase sonst stünde.
    private func fieldInTheWay() -> FieldLocator.Place {
        let area = screen.visibleFrame
        return .init(field: CGRect(x: area.midX - 300, y: area.minY + 20, width: 600, height: 80))
    }

    private func isRecording(_ overlay: NotchOverlay) -> Bool {
        if case .recording = overlay.model.state { return true }
        return false
    }

    /// Was in den Augenblick vor dem Aufgehen fällt, darf die Aufnahme nicht unsichtbar machen.
    func testNothingSwallowsTheOpening() {
        let events: [(String, (NotchOverlay) -> Void)] = [
            ("Bestätigung", { $0.confirm("Notiz gespeichert") }),
            ("Meeting beginnt", { $0.showMeeting(since: .now, sources: [.microphone]) }),
            ("Bildschirm geändert", { [unowned self] _ in changeScreen() }),
        ]
        for (name, event) in events {
            let overlay = makeOverlay()
            overlay.showRecording(handsFree: false)
            event(overlay)
            wait(for: name) { isRecording(overlay) }
            wait(0.2)
            XCTAssertTrue(isRecording(overlay), name)
        }
        let overlay = makeOverlay()
        overlay.showMeeting(since: .now, sources: [.microphone])
        overlay.showRecording(handsFree: false)
        overlay.endMeeting()
        wait(for: "Meeting endet") { isRecording(overlay) }
        overlay.hide()
        XCTAssertEqual(overlay.model.state, .hidden)
    }

    func testCancellingBeforeItOpensKeepsItClosed() {
        let overlay = makeOverlay()
        overlay.showRecording(handsFree: false)
        XCTAssertTrue(overlay.isShowingRecording)
        overlay.hide()
        wait(0.3)
        XCTAssertFalse(overlay.isShowingRecording)
    }

    /// Während die Blase noch zurückgleitet, beginnt schon das nächste Diktat.
    func testQuickFollowUpsDoNotShiftTheBubble() {
        let overlay = makeOverlay()
        overlay.showMeeting(since: .now, sources: [.microphone])
        expect(overlay, at: home(on: screen))
        place = fieldInTheWay()
        overlay.showRecording(handsFree: false)
        wait(for: "weicht aus") { isRecording(overlay) && overlay.panel.frame.minY > home(on: screen) }
        let raised = restingPlace(overlay)
        for pause in [0, 0.03, 0.08, 0.15] {
            overlay.hide()
            wait(pause)
            overlay.showRecording(handsFree: false)
            wait(for: "nimmt wieder auf") { isRecording(overlay) }
            expect(overlay, at: raised)
        }
        overlay.hide()
        expect(overlay, at: home(on: screen))
    }

    func testStaysAsideWhenTheAppDoesNotAnswer() {
        let overlay = makeOverlay()
        place = fieldInTheWay()
        overlay.showRecording(handsFree: false)
        wait(for: "weicht aus") { overlay.panel.frame.minY > home(on: screen) }
        let raised = restingPlace(overlay)
        place = nil
        overlay.showRecording(handsFree: true)
        wait(for: "freihändig") { overlay.model.state == .recording(handsFree: true) }
        expect(overlay, at: raised)
    }

    func testALateAnswerStillMovesIt() {
        let overlay = makeOverlay()
        holds = true
        overlay.showRecording(handsFree: false)
        wait(for: "geht ohne Auskunft auf") { isRecording(overlay) }
        expect(overlay, at: home(on: screen))
        answer?(fieldInTheWay())
        wait(for: "weicht aus") { overlay.panel.frame.minY > home(on: screen) }
    }

    /// Mitten im Diktat oder danach auf den anderen Monitor gewechselt: Dort gilt der gewohnte Platz, nicht der ausgewichene.
    func testOnAnotherScreenItStartsFromTheUsualPlace() throws {
        try XCTSkipIf(NSScreen.screens.count < 2, "braucht zwei Bildschirme")
        let other = NSScreen.screens[1]
        for state in ["nächstes Diktat", "Umwandeln"] {
            screen = NSScreen.screens[0]
            place = fieldInTheWay()
            let overlay = makeOverlay()
            overlay.showRecording(handsFree: false)
            wait(for: "weicht aus") { isRecording(overlay) && overlay.panel.frame.minY > home(on: screen) }
            screen = other
            place = nil
            if state == "Umwandeln" { overlay.showWorking() } else { overlay.showRecording(handsFree: false) }
            expect(overlay, at: home(on: other))
        }
    }

    /// Hell ist Voreinstellung; ein unbekannter gespeicherter Wert fällt darauf zurück.
    func testLightIsTheDefault() {
        let before = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        defer { UserDefaults.standard.setVolatileDomain(before, forName: UserDefaults.argumentDomain) }
        for (stored, tone) in [("unbekannt", OverlayTone.light), ("dark", .dark), ("system", .system)] {
            UserDefaults.standard.setVolatileDomain(before.merging(["anzeigeFarbe": stored]) { $1 }, forName: UserDefaults.argumentDomain)
            XCTAssertEqual(Settings.overlayTone, tone)
        }
        XCTAssertTrue(OverlayTone.light.isLight)
        XCTAssertFalse(OverlayTone.dark.isLight)
    }

    /// Hell hängt die Fläche unter der Kamera, dunkel wächst sie aus ihr heraus. Der Hinweis beim Meeting bleibt oben.
    func testLightHangsBelowTheCamera() throws {
        let screen = try XCTUnwrap(NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main)
        let light = NotchGeometry(screen, style: .notch, light: true), dark = NotchGeometry(screen, style: .notch, light: false)
        XCTAssertTrue(light.hangs(in: .recording(handsFree: false)))
        XCTAssertFalse(light.hangs(in: .meeting))
        XCTAssertFalse(dark.hangs(in: .recording(handsFree: false)))
        XCTAssertFalse(NotchGeometry(screen, style: .bubble, light: true).hangs(in: .working))
    }

    /// Umstellen in den Einstellungen wirkt sofort, auch während etwas zu sehen ist.
    func testToneChangesWhileVisible() {
        let overlay = makeOverlay()
        overlay.tone = .dark
        overlay.showRecording(handsFree: false)
        wait(for: "nimmt auf") { isRecording(overlay) }
        XCTAssertFalse(overlay.model.light)
        overlay.tone = .light
        wait(for: "ist hell und nimmt weiter auf") { overlay.model.light && isRecording(overlay) }
    }

    /// Hell und Dunkel schnell hintereinander angeklickt: Die Vorführung endet trotzdem von selbst.
    func testThePreviewEndsAfterAToneChange() {
        let clicked = makeOverlay(), system = makeOverlay()
        for overlay in [clicked, system] {
            overlay.tone = .dark
            overlay.preview()
            wait(for: "führt vor") { isRecording(overlay) }
            overlay.tone = .light
        }
        clicked.preview()  // so machen es die Einstellungen
        for overlay in [clicked, system] {
            wait(for: "führt in Hell vor") { isRecording(overlay) && overlay.model.light }
        }
        wait(for: "enden von selbst") { clicked.model.state == .hidden && system.model.state == .hidden }
    }

    private func changeScreen() {
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    func testAfterAScreenChangeItLooksForTheFieldAgain() {
        let overlay = makeOverlay()
        overlay.showRecording(handsFree: false)
        wait(for: "nimmt auf") { isRecording(overlay) }
        place = fieldInTheWay()
        overlay.model.geometry.floor += 300  // als hätte sie eben noch auf einem anderen Bildschirm gestanden
        changeScreen()
        wait(for: "weicht aus") { isRecording(overlay) && overlay.panel.frame.minY > home(on: screen) }
    }

    func testAMessageStillDisappearsAfterAScreenChange() {
        let overlay = makeOverlay()
        overlay.showMessage("Abgebrochen", seconds: 2)
        wait(for: "zeigt die Meldung") { overlay.model.state == .message("Abgebrochen") }
        changeScreen()
        XCTAssertEqual(overlay.model.state, .message("Abgebrochen"))
        wait(for: "verschwindet") { overlay.model.state == .hidden }
    }

    func testAMeetingThatBeganBeforeACancelledOpeningIsShown() {
        let overlay = makeOverlay()
        overlay.showRecording(handsFree: false)
        overlay.showMeeting(since: .now, sources: [.microphone])
        overlay.hide()
        wait(for: "zeigt das Meeting") { overlay.model.state == .meeting && overlay.panel.isVisible }
    }

    func testARestartWhileMovingLandsInTheRightPlace() {
        let overlay = makeOverlay()
        holds = true
        overlay.showRecording(handsFree: false)
        wait(for: "nimmt auf") { isRecording(overlay) }
        answer?(fieldInTheWay())
        wait(for: "gleitet") { overlay.panel.frame.minY > home(on: screen) }
        overlay.hide()
        holds = false
        overlay.showRecording(handsFree: false)
        wait(for: "nimmt wieder auf") { isRecording(overlay) }
        expect(overlay, at: home(on: screen))
    }

    func testTextIsForgottenAfterwards() {
        let overlay = makeOverlay()
        overlay.showRecording(handsFree: false)
        wait(for: "nimmt auf") { isRecording(overlay) }
        overlay.model.liveText = LiveText(confirmed: "streng geheim")
        wait(for: "setzt den Text") { !overlay.model.layout.places.isEmpty }
        overlay.showWorking()
        XCTAssertFalse(overlay.model.liveText.isEmpty)
        overlay.hide()
        wait(for: "vergisst den Text") { overlay.model.liveText.isEmpty && overlay.model.layout.places.isEmpty }
    }
}
