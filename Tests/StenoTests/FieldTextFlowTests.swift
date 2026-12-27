import AppKit
import Carbon.HIToolbox
import XCTest
@testable import Steno

/// Lesen, Ersetzen und Zurücknehmen bis zum Tastendruck – mit eigener Zwischenablage und einem Textfeld, das die Tasten
/// selbst bekommt. Die echte Ablage und fremde Apps bleiben unberührt.
final class FieldTextFlowTests: XCTestCase {
    private let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 100))
    private let other = NSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 100))
    private var focused: NSTextView?
    private var board: NSPasteboard!
    private var pressed: [CGKeyCode] = []
    /// Läuft unmittelbar vor jedem Tastendruck.
    private var beforeKey: (CGKeyCode) -> Void = { _ in }
    private var copyDelay = 0.0
    private var isReadOnly = false
    private var mayType = true

    override func setUp() {
        continueAfterFailure = false
        focused = view
        board = NSPasteboard.withUniqueName()
        board.setString("vom Nutzer", forType: .string)
        HotKeyMonitor.lastInput = 0
        TextInsertion.system = TextInsertion.System(
            pasteboard: board, mayType: { [unowned self] in self.mayType }, ownField: { [unowned self] in self.focused },
            press: { [unowned self] key, command in self.press(key, command) })
    }

    override func tearDown() {
        MainQueue.wait(upTo: 7) { self.board.string(forType: .string) == "vom Nutzer" }
        TextInsertion.system = TextInsertion.System()
        board.releaseGlobally()
    }

    /// Was eine App bei ⌘C, ⌘V und Rückschritt täte – immer im Feld, das gerade die Tastatur hat.
    private func press(_ key: CGKeyCode, _ command: Bool) {
        beforeKey(key)
        pressed.append(key)
        guard let field = focused, !isReadOnly || key == KeyLayout.c else { return }
        switch key {
        case KeyLayout.v where command: field.insertText(board.string(forType: .string) ?? "", replacementRange: field.selectedRange())
        case KeyLayout.c where command:
            let text = (field.string as NSString).substring(with: field.selectedRange())
            guard !text.isEmpty else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + copyDelay) { [board] in
                board?.clearContents()
                board?.setString(text, forType: .string)
            }
        case CGKeyCode(kVK_Delete): field.deleteBackward(nil)
        default: XCTFail("unerwartete Taste \(key)")
        }
    }

    private func write(_ text: String, select part: String? = nil) {
        view.string = text
        let range = part.map { (text as NSString).range(of: $0) } ?? NSRange(location: (text as NSString).length, length: 0)
        view.setSelectedRange(range)
    }

    private func findSelection() throws -> FieldText.Selection {
        var found: FieldText.Found?
        FieldText.find { found = $0 }
        guard case .selection(let selection) = found else { throw XCTSkip("keine Markierung") }
        return selection
    }

    private func replace(_ selection: FieldText.Selection, with text: String, isWanted: @escaping () -> Bool = { true }) throws -> FieldText.Replacement? {
        var outcome: FieldText.Outcome?
        FieldText.replace(selection, with: text, isWanted: isWanted) { outcome = $0 }
        MainQueue.wait { outcome != nil }
        if case .replaced(let replacement) = try XCTUnwrap(outcome) { return replacement }
        return nil
    }

    private func takeBack(_ text: String, keeping kept: String = "") -> Bool {
        var result: Bool?
        FieldText.takeBack(text, keeping: kept, in: TextInsertion.Target(canType: true, app: .current, field: .own(view))) { result = $0 }
        MainQueue.wait { result != nil }
        return result ?? false
    }

    // MARK: Ersetzen

    func testReplacesAndPutsBack() throws {
        write("Hallo schöne Welt", select: "schöne")
        let replacement = try XCTUnwrap(try replace(findSelection(), with: "👍🏽 kleine"))
        XCTAssertEqual(view.string, "Hallo 👍🏽 kleine Welt")
        XCTAssertEqual(replacement.original, "schöne")
        var back: Bool?
        FieldText.putBack(replacement) { back = $0 }
        MainQueue.wait { back != nil }
        XCTAssertEqual(back, true)
        XCTAssertEqual(view.string, "Hallo schöne Welt")
        MainQueue.wait { self.board.string(forType: .string) == "vom Nutzer" }
        XCTAssertEqual(board.string(forType: .string), "vom Nutzer")
    }

    /// Mit dem echten Sprachmodell, nur auf Wunsch: STENO_MODEL_TESTS=1 swift test --filter testTheRealModelEditsAndUndoes
    func testTheRealModelEditsAndUndoes() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["STENO_MODEL_TESTS"] == "1")
        let model = try XCTUnwrap(VoiceRewriter(TextModels.shared))
        let text = "hey tom, kannst du mir mal schnell die 14 zahlen vom april rüberschicken, aber nicht an frau lorenz, sonst krieg ich wirklich richtig ärger"
        for request in ["mach das kürzer", "formulier das förmlicher", "übersetz das ins Englische"] {
            view.string = "Vorher. " + text + " Nachher."
            let range = (view.string as NSString).range(of: text)
            view.setSelectedRange(range)
            let whisper = PromptedTranscriber(), microphone = SilentMicrophone()
            var output = VoiceEdit.Output()
            output.model = { model }
            output.isAway = { false }
            output.autoInsert = { true }
            output.vocabulary = { Vocabulary(words: [], replacements: []) }
            output.play = { _ in }
            output.find = { [view] in $0(.selection(FieldText.Selection(place: FieldText.Place(app: .current, field: .own(view), isEditable: true), text: text, range: range))) }
            let edit = VoiceEdit(overlay: NotchOverlay(locate: { $0(nil) }, opacity: 0), microphone: microphone, media: nil, output: output)
            edit.transcriber = { whisper }
            edit.keyChanged(.down(1_000))
            MainQueue.wait { microphone.isRunning }
            microphone.samples = Array(repeating: 0.1, count: 16_000)
            RunLoop.main.run(until: .now + 0.4)
            edit.keyChanged(.up(1_001))
            whisper.finish(request)
            MainQueue.wait(upTo: 60) { !edit.isBusy }
            print("\(request): \(view.string)")
            XCTAssertTrue(view.string.hasPrefix("Vorher. ") && view.string.hasSuffix(" Nachher."), view.string)
            XCTAssertFalse(view.string.contains(text), request)
            XCTAssertTrue(view.string.contains("14") && view.string.lowercased().contains("lorenz"), view.string)
            edit.undo()
            MainQueue.wait { self.view.string == "Vorher. " + text + " Nachher." }
            XCTAssertEqual(view.string, "Vorher. " + text + " Nachher.")
        }
    }

    func testAnotherFieldIsNeverTouched() throws {
        write("Hallo schöne Welt", select: "schöne")
        let selection = try findSelection()
        other.string = "fremd"
        focused = other
        XCTAssertNil(try replace(selection, with: "kleine"))
        XCTAssertEqual(pressed, [])
        XCTAssertEqual(other.string, "fremd")
        XCTAssertEqual(view.string, "Hallo schöne Welt")
    }

    func testAnotherSelectionIsNeverTouched() throws {
        write("ja und ja", select: "ja")
        let selection = try findSelection()
        view.setSelectedRange(NSRange(location: 7, length: 2))
        XCTAssertNil(try replace(selection, with: "nein"))
        XCTAssertEqual(view.string, "ja und ja")
        XCTAssertEqual(pressed, [])
    }

    /// Abgebrochen, getippt oder geklickt, während der Text schon auf dem Weg war.
    func testWhatIsNoLongerWantedIsNotPasted() throws {
        write("Hallo schöne Welt", select: "schöne")
        XCTAssertNil(try replace(findSelection(), with: "kleine", isWanted: { false }))
        let selection = try findSelection()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { HotKeyMonitor.lastInput = ProcessInfo.processInfo.systemUptime }
        XCTAssertNil(try replace(selection, with: "kleine"))
        XCTAssertEqual(pressed, [])
        XCTAssertEqual(view.string, "Hallo schöne Welt")
    }

    func testAReadOnlyFieldIsNoticed() throws {
        write("Hallo schöne Welt", select: "schöne")
        isReadOnly = true
        XCTAssertNil(try replace(findSelection(), with: "kleine"))
        XCTAssertEqual(view.string, "Hallo schöne Welt")
    }

    func testNothingIsPastedIntoALockedMac() throws {
        write("Hallo schöne Welt", select: "schöne")
        let selection = try findSelection()
        mayType = false
        XCTAssertNil(try replace(selection, with: "kleine"))
        XCTAssertEqual(pressed, [])
        var found: FieldText.Found?
        FieldText.find { found = $0 }
        guard case .secure = found else { return XCTFail("dort wird auch nichts gelesen") }
    }

    func testPuttingBackLeavesAChangedTextAlone() throws {
        write("Hallo schöne Welt", select: "schöne")
        let replacement = try XCTUnwrap(try replace(findSelection(), with: "kleine"))
        view.string = "Hallo keine Welt"
        pressed = []
        var back: Bool?
        FieldText.putBack(replacement) { back = $0 }
        MainQueue.wait { back != nil }
        XCTAssertEqual(back, false)
        XCTAssertEqual(pressed, [])
        XCTAssertEqual(view.string, "Hallo keine Welt")
    }

    // MARK: Über ⌘C

    private var place: FieldText.Place { FieldText.Place(app: .current, field: .own(view), isEditable: true) }

    private func copySelection() -> FieldText.Selection? {
        var result: FieldText.Selection??
        FieldText.copySelection(in: place) { result = .some($0) }
        MainQueue.wait { result != nil }
        return result ?? nil
    }

    func testCopiesTheSelectionAndRestoresTheClipboard() throws {
        write("Hallo schöne Welt", select: "schöne")
        copyDelay = 0.2
        let selection = try XCTUnwrap(copySelection())
        XCTAssertEqual(selection.text, "schöne")
        XCTAssertEqual(board.string(forType: .string), "vom Nutzer")
        XCTAssertNotNil(try replace(selection, with: "kleine"))
        XCTAssertEqual(view.string, "Hallo kleine Welt")
        XCTAssertEqual(pressed, [KeyLayout.c, KeyLayout.c, KeyLayout.v, KeyLayout.c], "davor und danach noch einmal nachgesehen")
    }

    func testACopiedSelectionThatChangedIsNotReplaced() throws {
        write("Hallo schöne Welt", select: "schöne")
        let selection = try XCTUnwrap(copySelection())
        view.setSelectedRange(NSRange(location: 0, length: 5))
        XCTAssertNil(try replace(selection, with: "kleine"))
        XCTAssertEqual(view.string, "Hallo schöne Welt")
        XCTAssertEqual(board.string(forType: .string), "vom Nutzer")
    }

    func testAReadOnlyFieldIsNoticedByCopyingAgain() throws {
        write("Hallo schöne Welt", select: "schöne")
        isReadOnly = true
        XCTAssertNil(try replace(XCTUnwrap(copySelection()), with: "kleine"))
        XCTAssertEqual(view.string, "Hallo schöne Welt")
        XCTAssertEqual(board.string(forType: .string), "vom Nutzer")
    }

    /// Dasselbe Wort an anderer Stelle: ⌘C kann beide nicht unterscheiden, ein Klick dazwischen verrät es.
    func testTheSameWordElsewhereIsNotReplaced() throws {
        write("ja und ja", select: "ja")
        let selection = try XCTUnwrap(copySelection())
        HotKeyMonitor.lastInput = ProcessInfo.processInfo.systemUptime
        view.setSelectedRange(NSRange(location: 7, length: 2))
        XCTAssertNil(try replace(selection, with: "nein"))
        XCTAssertEqual(view.string, "ja und ja")
    }

    /// Eine hängende App kopiert erst, wenn Steno schon aufgegeben hat.
    func testALateCopyDoesNotReplaceTheClipboard() {
        write("Hallo schöne Welt", select: "schöne")
        copyDelay = 1.9
        XCTAssertNil(copySelection())
        XCTAssertEqual(board.string(forType: .string), "vom Nutzer")
        let change = board.changeCount
        MainQueue.wait { self.board.changeCount > change && self.board.string(forType: .string) == "vom Nutzer" }
        XCTAssertGreaterThan(board.changeCount, change)
        XCTAssertEqual(board.string(forType: .string), "vom Nutzer")
    }

    /// … und fügt erst ein, wenn die Zwischenablage sonst schon wieder die alte wäre.
    func testALatePasteStillGetsTheNewText() throws {
        write("Hallo schöne Welt", select: "schöne")
        let selection = try findSelection()
        TextInsertion.system.press = { [unowned self] _, _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.9) {
                self.view.insertText(self.board.string(forType: .string) ?? "", replacementRange: self.view.selectedRange())
            }
        }
        _ = try replace(selection, with: "kleine")
        MainQueue.wait { self.view.string != "Hallo schöne Welt" }
        XCTAssertEqual(view.string, "Hallo kleine Welt")
    }

    /// Dasselbe, wenn die Stelle unbekannt ist: Das leere ⌘C danach legt die alte Ablage nicht zu früh zurück.
    func testALatePasteAfterCopyingStillGetsTheNewText() throws {
        write("Hallo schöne Welt", select: "schöne")
        let selection = try XCTUnwrap(copySelection())
        TextInsertion.system.press = { [unowned self] key, command in
            guard key == KeyLayout.v else { return self.pressed.contains(KeyLayout.v) ? () : self.press(key, command) }
            self.pressed.append(key)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                self.view.insertText(self.board.string(forType: .string) ?? "", replacementRange: self.view.selectedRange())
            }
        }
        _ = try replace(selection, with: "kleine")
        MainQueue.wait { self.view.string != "Hallo schöne Welt" }
        XCTAssertEqual(view.string, "Hallo kleine Welt")
    }

    func testCopyingNothingLeavesTheClipboardAlone() {
        write("Hallo")
        let change = board.changeCount
        XCTAssertNil(copySelection())
        XCTAssertEqual(board.changeCount, change)
        XCTAssertEqual(board.string(forType: .string), "vom Nutzer")
    }

    /// Ein Diktat liegt noch in der Ablage: Danach muss trotzdem der Inhalt von davor zurückkommen.
    func testCopyingRightAfterAPasteKeepsTheOriginalClipboard() throws {
        write("Eins ")
        var done = false
        TextInsertion.paste("Zwei", into: place.target, missed: { XCTFail("eingefügt") }) { _ in done = true }
        MainQueue.wait { done }
        write("Hallo schöne Welt", select: "schöne")
        XCTAssertEqual(copySelection()?.text, "schöne")
        XCTAssertEqual(board.string(forType: .string), "vom Nutzer")
        write("Hallo")
        done = false
        TextInsertion.paste("Drei", into: place.target, missed: { XCTFail("eingefügt") }) { _ in done = true }
        MainQueue.wait { done }
        XCTAssertNil(copySelection())
        MainQueue.wait { self.board.string(forType: .string) == "vom Nutzer" }
        XCTAssertEqual(board.string(forType: .string), "vom Nutzer")
    }

    /// Nach dem Einsetzen sieht Steno über ⌘C nach. Was der Nutzer in der Zeit selbst kopiert, bleibt.
    func testACopyByTheUserDuringTheCheckStays() throws {
        write("Hallo schöne Welt", select: "schöne")
        let selection = try XCTUnwrap(copySelection())
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            HotKeyMonitor.lastInput = ProcessInfo.processInfo.systemUptime
            self.board.clearContents()
            self.board.setString("neu vom Nutzer", forType: .string)
        }
        XCTAssertNotNil(try replace(selection, with: "kleine"))
        MainQueue.spin(3.5)
        XCTAssertEqual(board.string(forType: .string), "neu vom Nutzer")
        board.clearContents()
        board.setString("vom Nutzer", forType: .string)
    }

    /// Wird doch nicht eingesetzt, liegt gleich wieder der alte Inhalt in der Ablage.
    func testNotPastingRestoresTheClipboardAtOnce() throws {
        write("Hallo schöne Welt", select: "schöne")
        XCTAssertNil(try replace(findSelection(), with: "kleine", isWanted: { false }))
        XCTAssertEqual(board.string(forType: .string), "vom Nutzer")
    }

    /// Hat der Nutzer während der Rückfrage selbst kopiert, wird weder seins eingefügt noch überschrieben.
    func testACopyByTheUserInBetweenWins() {
        write("Eins ")
        var missed = false
        TextInsertion.paste("Zwei", into: place.target, confirm: { answer in
            self.board.clearContents()
            self.board.setString("gerade kopiert", forType: .string)
            answer(true)
        }, missed: { missed = true }) { _ in XCTFail("nichts einfügen") }
        MainQueue.wait { missed }
        MainQueue.spin(1.7)
        XCTAssertEqual(view.string, "Eins ")
        XCTAssertEqual(board.string(forType: .string), "gerade kopiert")
        board.clearContents()
        board.setString("vom Nutzer", forType: .string)
    }

    // MARK: Das vorige Diktat streichen

    func testTakesTheDictationBack() {
        write("Hallo. Eins ist gut. Zwei ist besser.")
        XCTAssertTrue(takeBack(" Eins ist gut. Zwei ist besser.", keeping: " Eins ist gut."))
        XCTAssertEqual(view.string, "Hallo. Eins ist gut.")
        XCTAssertTrue(takeBack(" Eins ist gut."))
        XCTAssertEqual(view.string, "Hallo.")
        XCTAssertEqual(view.selectedRange(), NSRange(location: 6, length: 0))
    }

    func testOnlyInTheFieldItWentTo() {
        write("Danke.")
        other.string = "Danke."
        other.setSelectedRange(NSRange(location: 6, length: 0))
        focused = other
        XCTAssertFalse(takeBack("Danke."))
        XCTAssertEqual(other.string, "Danke.")
        XCTAssertEqual(view.string, "Danke.")
        XCTAssertEqual(pressed, [])
    }

    /// Klickt jemand genau zwischen Markieren und Löschen, bleibt alles stehen – auch keine Markierung, die der nächste
    /// Tastendruck überschreiben würde.
    func testAClickInBetweenKeepsTheText() {
        write("Hallo. Danke.")
        HotKeyMonitor.lastInput = ProcessInfo.processInfo.systemUptime + 60
        XCTAssertFalse(takeBack(" Danke."))
        XCTAssertEqual(view.string, "Hallo. Danke.")
        XCTAssertEqual(view.selectedRange(), NSRange(location: 13, length: 0))
        XCTAssertEqual(pressed, [])
    }

    func testWithoutAKnownFieldNothingIsDeleted() {
        write("Danke.")
        var result: Bool?
        FieldText.takeBack("Danke.", keeping: "", in: TextInsertion.Target(canType: true, app: .current)) { result = $0 }
        XCTAssertEqual(result, false)
        XCTAssertEqual(view.string, "Danke.")
    }
}
