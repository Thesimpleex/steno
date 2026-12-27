import AppKit
import XCTest
@testable import Steno

/// Lesen und Markieren in einem echten Textfeld, das nie auf dem Bildschirm erscheint.
final class FieldTextTests: XCTestCase {
    private let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 100))
    private var field: FieldText.Field { .own(view) }

    private func write(_ text: String, cursorAt location: Int? = nil, length: Int = 0) {
        view.string = text
        view.setSelectedRange(NSRange(location: location ?? (text as NSString).length, length: length))
    }

    func testFindsTheDictationRightBeforeTheCursor() {
        write("Hallo. Eins ist gut. Zwei ist besser.")
        let tail = field.tail(of: " Eins ist gut. Zwei ist besser.", keeping: " Eins ist gut.")
        XCTAssertEqual(tail?.text, " Zwei ist besser.")
        XCTAssertEqual(tail?.range, NSRange(location: 20, length: 17))
        let whole = field.tail(of: " Eins ist gut. Zwei ist besser.", keeping: "")
        XCTAssertEqual(whole?.range, NSRange(location: 6, length: 31))
    }

    func testLeavesAChangedFieldAlone() {
        let text = "Eins ist gut."
        write("Eins ist gut. Und mehr")
        XCTAssertNil(field.tail(of: text, keeping: ""), "danach wurde weitergeschrieben")
        write("Eins ist gut", cursorAt: nil)
        XCTAssertNil(field.tail(of: text, keeping: ""), "der Punkt wurde gelöscht")
        write("Eins ist gut.", cursorAt: 4)
        XCTAssertNil(field.tail(of: text, keeping: ""), "der Cursor steht woanders")
        write("Eins ist gut.", cursorAt: 5, length: 3)
        XCTAssertNil(field.tail(of: text, keeping: ""), "es ist etwas markiert")
        write("")
        XCTAssertNil(field.tail(of: text, keeping: ""), "die Nachricht ist schon abgeschickt")
        XCTAssertNil(field.tail(of: "", keeping: ""))
    }

    func testCountsEmojiLikeTheTextField() {
        write("👍🏽 Ja. 👨‍👩‍👧 Nein.")
        let tail = field.tail(of: "👍🏽 Ja. 👨‍👩‍👧 Nein.", keeping: "👍🏽 Ja.")
        XCTAssertEqual(tail?.text, " 👨‍👩‍👧 Nein.")
        XCTAssertTrue(field.select(tail!.range, holding: tail!.text))
        XCTAssertEqual(field.selectedText, " 👨‍👩‍👧 Nein.")
    }

    func testSelectsOnlyWhatIsStillThere() {
        write("Hallo schöne Welt")
        XCTAssertTrue(field.select(NSRange(location: 6, length: 6), holding: "schöne"))
        XCTAssertTrue(field.holds("schöne", selectedAt: NSRange(location: 6, length: 6)))
        write("Hallo ganze Welt", cursorAt: 2)
        XCTAssertFalse(field.select(NSRange(location: 6, length: 6), holding: "schöne"))
        XCTAssertFalse(field.select(NSRange(location: 90, length: 6), holding: "schöne"))
        XCTAssertEqual(view.selectedRange(), NSRange(location: 2, length: 0), "der Cursor bleibt, wo er war")
    }

    func testAnotherSelectionOfTheSameTextIsNotTheSame() {
        write("ja und ja", cursorAt: 7, length: 2)
        XCTAssertTrue(field.holds("ja", selectedAt: NSRange(location: 7, length: 2)))
        XCTAssertFalse(field.holds("ja", selectedAt: NSRange(location: 0, length: 2)))
    }

    func testWhatCanBeReplaced() {
        typealias Traits = FieldText.Traits
        XCTAssertTrue(Traits(role: "AXTextArea").isEditable)
        XCTAssertTrue(Traits(role: "AXGroup", isSettable: true).isEditable, "ein Editor auf einer Webseite")
        XCTAssertFalse(Traits(role: "AXWebArea").isEditable, "eine Webseite zum Lesen")
        XCTAssertFalse(Traits(role: "AXTextArea", isTerminal: true).isEditable)
        XCTAssertFalse(Traits(role: "AXTextField", isSecure: true, isSettable: true).isEditable)
    }

    func testWhenToAskWithCopy() {
        typealias Traits = FieldText.Traits
        XCTAssertTrue(Traits(role: "AXTextArea").knowsItsSelection)
        XCTAssertFalse(Traits(role: "AXTextArea", isTypingApp: true).knowsItsSelection, "VS Code verrät sie nicht")
        XCTAssertFalse(Traits(role: "AXTextArea", isWeb: true).knowsItsSelection, "Google Docs nutzt ein leeres Hilfsfeld")
        XCTAssertTrue(Traits(role: "AXTextArea", isWeb: true, characters: 20).knowsItsSelection)
        XCTAssertFalse(Traits(role: "AXOutline").mayHoldText, "im Finder würde ⌘C Dateien kopieren")
        XCTAssertFalse(Traits(role: "AXButton").mayHoldText)
    }

    /// Nichts markiert heißt in vielen Editoren: ⌘C kopiert die ganze Zeile. Eine eigene Ablage, nie die echte.
    func testWhatCountsAsACopiedSelection() {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        func copied(_ text: String) -> String? {
            board.clearContents()
            board.setString(text, forType: .string)
            return TextInsertion.copiedSelection(in: board)
        }
        XCTAssertEqual(copied("ein Wort"), "ein Wort")
        XCTAssertEqual(copied("zwei\nZeilen\n"), "zwei\nZeilen\n")
        XCTAssertNil(copied("    let x = 1\n"))
        XCTAssertNil(copied(" \n "))
        board.clearContents()
        board.writeObjects([NSURL(fileURLWithPath: "/tmp/datei.txt")])
        XCTAssertNil(TextInsertion.copiedSelection(in: board))
    }
}
