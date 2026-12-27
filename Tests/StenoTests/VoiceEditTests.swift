import AppKit
import XCTest
@testable import Steno

/// „Ändern per Stimme“ mit Attrappen: Es wird nichts aufgenommen und in keine App geschrieben.
final class VoiceEditTests: XCTestCase {
    private var microphone: SilentMicrophone!
    private var whisper: PromptedTranscriber!
    private var overlay: NotchOverlay!
    private var edit: VoiceEdit!
    private var found = FieldText.Found.nothing
    private var copied: FieldText.Selection?
    private var outcome: ((FieldText.Selection, String) -> FieldText.Outcome)!
    private var replaced: [String] = []
    /// Hält das Einsetzen an, das in Wirklichkeit einen Moment dauert.
    private var delaysReplacing = false
    private var finishReplacing: (() -> Void)?
    private var putBack: [String] = []
    private var putsBack = true
    private var clipboard: [String] = []
    private var instructions: [String] = []
    private var autoInsert = true
    private var time: TimeInterval = 1_000
    private let place = FieldText.Place(app: .current, field: .own(NSTextView()), isEditable: true)

    override func setUp() {
        continueAfterFailure = false
        microphone = SilentMicrophone()
        whisper = PromptedTranscriber()
        overlay = NotchOverlay(locate: { $0(nil) }, opacity: 0)
        outcome = { selection, text in
            .replaced(FieldText.Replacement(place: selection.place, original: selection.text, text: text, range: NSRange(location: 0, length: 1)))
        }
        var output = VoiceEdit.Output()
        output.find = { [unowned self] in $0(self.found) }
        output.copySelection = { [unowned self] _, done in done(self.copied) }
        output.replace = { [unowned self] selection, text, isWanted, done in
            let finish = {
                guard isWanted() else { return done(.moved) }
                self.replaced.append(text)
                done(self.outcome(selection, text))
            }
            if self.delaysReplacing { self.finishReplacing = finish } else { finish() }
        }
        output.putBack = { [unowned self] replacement, done in
            self.putBack.append(replacement.original)
            done(self.putsBack)
        }
        output.copy = { [unowned self] in self.clipboard.append($0) }
        output.isAway = { false }
        output.autoInsert = { [unowned self] in self.autoInsert }
        output.vocabulary = { Vocabulary(words: [], replacements: []) }
        output.play = { _ in }
        edit = VoiceEdit(overlay: overlay, microphone: microphone, media: nil, output: output)
        edit.transcriber = { [unowned self] in self.whisper }
        use { text, instruction in "\(instruction)(\(text))" }
        found = selection("Hallo Welt")
    }

    override func tearDown() {
        edit.cancel()
        overlay.hide()
    }

    // MARK: Der normale Weg

    func testReplacesTheSelection() {
        ask("Kürzer")
        XCTAssertEqual(replaced, ["Kürzer(Hallo Welt)"])
        XCTAssertEqual(message, L("Geändert. ⌘Z nimmt es zurück."))
        XCTAssertFalse(edit.isBusy)
        XCTAssertTrue(clipboard.isEmpty)
    }

    func testKeepsTheSpaceAroundTheSelection() {
        found = selection("  Hallo Welt \n")
        ask("Kürzer")
        XCTAssertEqual(replaced, ["  Kürzer(Hallo Welt) \n"])
        XCTAssertEqual(VoiceEdit.split(" \n ").core, "")
        XCTAssertEqual(VoiceEdit.split("ab").core, "ab")
    }

    /// Ein Auftrag wie „Streich den letzten Satz“ geht wörtlich an das Modell.
    func testDictationCommandsAreInstructionsHere() {
        ask("Streich den letzten Satz.")
        XCTAssertEqual(replaced, ["Streich den letzten Satz.(Hallo Welt)"])
    }

    /// Erst nach dem Loslassen lässt sich die Markierung über ⌘C holen.
    func testAsksForTheSelectionAfterwardsIfTheAppIsSilent() {
        found = .unclear(place)
        copied = FieldText.Selection(place: place, text: "Aus dem Editor")
        ask("Kürzer")
        XCTAssertEqual(replaced, ["Kürzer(Aus dem Editor)"])
    }

    // MARK: Hinweise

    func testWithoutASelectionThereIsAHint() {
        found = .nothing
        press()
        MainQueue.wait { self.message != nil }
        XCTAssertEqual(message, L("Markier zuerst den Text, den du ändern möchtest."))
        XCTAssertFalse(microphone.isRunning)
        release()
        found = .unclear(place)
        ask("Kürzer")
        XCTAssertEqual(message, L("Markier zuerst den Text, den du ändern möchtest."))
        XCTAssertTrue(replaced.isEmpty)
    }

    func testPasswordFieldsAreLeftAlone() {
        found = .secure
        press()
        MainQueue.wait { self.message != nil }
        XCTAssertEqual(message, L("Bei Passwörtern und sicherer Eingabe ändert Steno nichts."))
        XCTAssertFalse(microphone.isRunning)
    }

    func testWithoutAModelThereIsAHint() {
        edit.output.model = { nil }
        press()
        MainQueue.wait { self.message != nil }
        XCTAssertEqual(message, L("Zum Ändern per Stimme fehlt noch das Sprachmodell für Text."))
        XCTAssertFalse(microphone.isRunning)
        release()
        edit.output.model = { TestModel(isReady: false) { text, _ in text } }
        press()
        MainQueue.wait { self.message == L("Das Sprachmodell für Text ist noch nicht bereit.") }
        XCTAssertEqual(message, L("Das Sprachmodell für Text ist noch nicht bereit."))
    }

    func testVeryLongSelectionsAreRefused() {
        found = selection(String(repeating: "a", count: VoiceEdit.longestText + 1))
        press()
        MainQueue.wait { self.message != nil }
        XCTAssertFalse(microphone.isRunning)
        XCTAssertNotNil(message)
    }

    /// Wer mit der Taste nur ein Sonderzeichen tippt (rechte ⌥ + L), sieht weder Hinweis noch Aufnahme.
    func testAShortcutDoesNothing() {
        found = .nothing
        press()
        MainQueue.spin(0.3)
        edit.keyChanged(.chord(time + 0.3))
        MainQueue.spin(0.4)
        XCTAssertNil(message)
        found = selection("Hallo Welt")
        listen()
        edit.keyChanged(.chord(time + 0.4))
        XCTAssertFalse(microphone.isRunning)
        XCTAssertFalse(edit.isBusy)
    }

    func testAShortTapDoesNothing() {
        press()
        edit.keyChanged(.up(time + 0.1))
        MainQueue.spin(0.6)
        XCTAssertFalse(microphone.isRunning)
        XCTAssertNil(message)
    }

    func testNotWhileDictating() {
        edit.isBlocked = { true }
        press()
        MainQueue.spin(0.3)
        XCTAssertFalse(edit.isBusy)
    }

    // MARK: Nichts geht ins falsche Feld

    /// Die Markierung ist weg: Das Ergebnis erscheint an der Notch, geschrieben wird nichts.
    func testAMovedSelectionShowsTheResultInstead() {
        outcome = { _, _ in .moved }
        ask("Kürzer")
        XCTAssertEqual(message, L("Die Markierung ist nicht mehr da. Hier ist der neue Text:"))
        MainQueue.wait { self.overlay.model.state == .result("Kürzer(Hallo Welt)") }
        XCTAssertEqual(overlay.model.state, .result("Kürzer(Hallo Welt)"))
        XCTAssertFalse(edit.canUndo)
    }

    /// Text auf einer Webseite oder im Terminal lässt sich nicht ersetzen.
    func testReadOnlyTextOnlyShowsTheResult() {
        found = .selection(FieldText.Selection(place: FieldText.Place(app: .current), text: "Hello", range: nil))
        ask("Übersetze")
        XCTAssertTrue(replaced.isEmpty)
        XCTAssertEqual(overlay.model.state, .result("Übersetze(Hello)"))
    }

    func testCopyOnlyModeNeverPastes() {
        autoInsert = false
        ask("Kürzer")
        XCTAssertTrue(replaced.isEmpty)
        XCTAssertEqual(clipboard, ["Kürzer(Hallo Welt)"])
    }

    // MARK: Abbrechen und Fehler

    func testEscapeStopsListening() {
        listen()
        XCTAssertTrue(edit.takes(.escape))
        XCTAssertFalse(microphone.isRunning)
        XCTAssertEqual(message, L("Abgebrochen"))
        release()
        XCTAssertTrue(whisper.waiting.isEmpty)
    }

    /// Ein Ergebnis, das nach dem Abbrechen noch kommt, darf nichts mehr verändern.
    func testEscapeWhileTheModelWorksKeepsTheText() {
        edit.output.model = { TestModel(seconds: 0.2) { text, _ in "NEU " + text } }
        start("Kürzer")
        XCTAssertTrue(edit.takes(.escape))
        MainQueue.spin(0.4)
        XCTAssertTrue(replaced.isEmpty)
    }

    func testLockingTheMacStopsEverything() {
        listen()
        edit.cancel()
        XCTAssertFalse(microphone.isRunning)
        XCTAssertFalse(edit.isBusy)
    }

    func testAFailingModelKeepsTheText() {
        use { _, _ in throw TestModel.Failure() }
        ask("Kürzer")
        XCTAssertEqual(message, L("Das hat nicht geklappt. Dein Text ist unverändert."))
        use { _, _ in "  \n" }
        ask("Kürzer")
        XCTAssertEqual(message, L("Das hat nicht geklappt. Dein Text ist unverändert."))
        use { text, _ in text }
        ask("Kürzer")
        XCTAssertEqual(message, L("Dein Text ist unverändert geblieben."))
        XCTAssertTrue(replaced.isEmpty)
    }

    func testAModelThatHangsIsGivenUp() {
        edit.patience = 0.1
        edit.output.model = { TestModel(seconds: 30) { text, _ in text } }
        ask("Kürzer")
        XCTAssertEqual(message, L("Das hat zu lange gedauert. Dein Text ist unverändert."))
        XCTAssertFalse(edit.isBusy)
    }

    func testSilenceIsNotAnInstruction() {
        listen()
        microphone.samples = TestAudio.silence(1)
        MainQueue.spin(0.35)
        release()
        whisper.finish("")
        XCTAssertEqual(message, L("Nichts verstanden"))
        XCTAssertTrue(replaced.isEmpty)
    }

    /// Return und die Diktier-Taste gehören währenddessen nicht dem Diktat; ⌃⌥N bleibt frei.
    func testKeysBelongToTheEditWhileItRuns() {
        XCTAssertFalse(edit.takes(.send))
        listen()
        XCTAssertTrue(edit.takes(.send))
        XCTAssertTrue(edit.takes(.down(time)))
        XCTAssertFalse(edit.takes(.note))
        XCTAssertTrue(microphone.isRunning)
    }

    /// Wer nicht auf das Modell warten will und diktiert, wird gehört.
    func testDictatingWhileTheModelWorksGoesFirst() {
        edit.output.model = { TestModel(seconds: 0.2) { text, _ in "NEU " + text } }
        start("Kürzer")
        XCTAssertFalse(edit.takes(.pasteLast))
        XCTAssertTrue(edit.isBusy)
        edit.dictationStarted()
        XCTAssertFalse(edit.isBusy)
        MainQueue.spin(0.4)
        XCTAssertTrue(replaced.isEmpty)
    }

    /// ⌥L für @, während das Modell rechnet, ist noch kein Diktat.
    func testAShortcutWhileTheModelWorksChangesNothing() {
        edit.output.model = { TestModel(seconds: 0.2) { text, _ in "NEU " + text } }
        start("Kürzer")
        XCTAssertFalse(edit.takes(.down(time)))
        XCTAssertFalse(edit.takes(.chord(time + 0.05)))
        XCTAssertFalse(edit.takes(.up(time + 0.1)))
        MainQueue.wait { !self.edit.isBusy }
        XCTAssertEqual(replaced, ["NEU Hallo Welt"])
    }

    /// Die eigene Aufnahme meldet sich beim Diktat – das darf sie nicht selbst abbrechen.
    func testItsOwnRecordingIsNoDictation() {
        listen()
        edit.dictationStarted()
        XCTAssertTrue(microphone.isRunning)
    }

    /// Losgelassen, bevor eine träge App sagt, was markiert ist: Das soll nicht wortlos verpuffen.
    func testASlowAppIsReported() {
        var answer: ((FieldText.Found) -> Void)?
        edit.output.find = { answer = $0 }
        press()
        MainQueue.wait { answer != nil }
        release()
        XCTAssertEqual(message, L("Die App antwortet gerade nicht. Versuch es gleich noch einmal."))
        answer?(found)
        XCTAssertFalse(microphone.isRunning)
        overlay.hide()
        press()
        edit.keyChanged(.up(time + 0.3))
        XCTAssertNil(message, "nur angetippt")
    }

    /// Ein Bild in der Markierung käme weder durch das Modell noch über Steno zurück.
    func testASelectionWithAnImageIsOnlyShown() {
        found = selection("Hallo \u{FFFC} Welt")
        ask("Kürzer")
        XCTAssertTrue(replaced.isEmpty)
        XCTAssertEqual(overlay.model.state, .result("Kürzer(Hallo \u{FFFC} Welt)"))
    }

    /// Esc, wenn das Ergebnis schon da, aber noch nicht eingesetzt ist.
    func testEscapeRightBeforeReplacingKeepsTheText() {
        delaysReplacing = true
        start("Kürzer")
        MainQueue.wait { self.finishReplacing != nil }
        XCTAssertTrue(edit.takes(.escape))
        finishReplacing?()
        XCTAssertTrue(replaced.isEmpty)
        XCTAssertEqual(message, L("Abgebrochen"))
    }

    /// Kommt Esc nach dem ⌘V, ist der Text geändert – das steht dann da, und zurücknehmen geht.
    func testEscapeTooLateIsHonest() {
        var finish: (() -> Void)?
        let place = self.place
        edit.output.replace = { selection, text, _, done in
            finish = { done(.replaced(FieldText.Replacement(place: place, original: selection.text, text: text))) }
        }
        start("Kürzer")
        MainQueue.wait { finish != nil }
        XCTAssertTrue(edit.takes(.escape))
        finish?()
        XCTAssertEqual(message, L("Geändert. ⌘Z nimmt es zurück."))
        XCTAssertTrue(edit.canUndo)
    }

    /// Die Zeitgrenze gilt dem Modell, nicht dem Einsetzen danach.
    func testTheTimeLimitEndsWithTheModel() {
        edit.patience = 0.2
        delaysReplacing = true
        start("Kürzer")
        MainQueue.wait { self.finishReplacing != nil }
        MainQueue.spin(0.4)
        XCTAssertTrue(edit.isBusy)
        finishReplacing?()
        XCTAssertEqual(message, L("Geändert. ⌘Z nimmt es zurück."))
    }

    /// Nach dem Überlegen doch noch ⌘C statt eines Auftrags.
    func testALateShortcutAlsoStopsListening() {
        listen()
        edit.keyChanged(.chord(time + 4))
        XCTAssertFalse(microphone.isRunning)
        XCTAssertEqual(message, L("Abgebrochen"))
    }

    func testAHoleInTheRecordingIsNoInstruction() {
        listen()
        microphone.samples = TestAudio.speech(1)
        microphone.isIncomplete = true
        MainQueue.spin(0.35)
        release()
        XCTAssertTrue(whisper.waiting.isEmpty)
        XCTAssertEqual(message, L("Das Mikrofon ist ausgefallen. Dein Text ist unverändert."))
    }

    func testAHintDoesNotCoverADictationToCopy() {
        found = .nothing
        overlay.showResult("Noch zu kopieren")
        press()
        MainQueue.spin(0.7)
        XCTAssertEqual(overlay.model.state, .result("Noch zu kopieren"))
        XCTAssertFalse(edit.isBusy)
    }

    // MARK: Zurücknehmen

    func testUndoPutsTheOldTextBack() {
        XCTAssertFalse(edit.canUndo)
        ask("Kürzer")
        XCTAssertTrue(edit.canUndo)
        edit.undo()
        XCTAssertEqual(putBack, ["Hallo Welt"])
        XCTAssertEqual(message, L("Zurückgenommen"))
        XCTAssertFalse(edit.canUndo, "nur einmal")
    }

    func testUndoShowsTheOldTextIfTheFieldChanged() {
        ask("Kürzer")
        putsBack = false
        edit.undo()
        MainQueue.wait { self.overlay.model.state == .result("Hallo Welt") }
        XCTAssertEqual(overlay.model.state, .result("Hallo Welt"))
    }

    func testClearingTheHistoryForgetsTheOldText() {
        ask("Kürzer")
        edit.forget()
        XCTAssertFalse(edit.canUndo)
    }

    // MARK: Die Taste

    func testTheEditKeyNeverEqualsTheDictationKey() {
        for dictation in HotKey.allCases {
            for chosen in HotKey.allCases { XCTAssertNotEqual(VoiceOptions.editKey(chosen, besides: dictation), dictation) }
            XCTAssertNil(VoiceOptions.editKey(nil, besides: dictation))
        }
        XCTAssertEqual(VoiceOptions.editKey(.rightOption, besides: .leftOption), .rightOption)
    }

    // MARK: Hilfen

    private var message: String? {
        MainQueue.settle()
        if case .message(let text) = overlay.model.state { return text }
        return nil
    }

    private func selection(_ text: String) -> FieldText.Found {
        .selection(FieldText.Selection(place: place, text: text, range: NSRange(location: 0, length: (text as NSString).length)))
    }

    private func use(_ change: @escaping @Sendable (String, String) throws -> String) {
        edit.output.model = { TestModel(change: change) }
    }

    private func press() {
        time += 10
        edit.keyChanged(.down(time))
    }

    private func release() { edit.keyChanged(.up(time + 5)) }

    private func listen() {
        press()
        MainQueue.wait { self.microphone.isRunning }
        XCTAssertTrue(microphone.isRunning)
    }

    /// Bis der Auftrag beim Modell ist.
    private func start(_ instruction: String) {
        listen()
        microphone.samples = TestAudio.speech(1)
        MainQueue.spin(0.35)
        release()
        whisper.finish(instruction)
    }

    /// Ein ganzer Durchgang, bis nichts mehr läuft.
    private func ask(_ instruction: String) {
        start(instruction)
        MainQueue.wait { !self.edit.isBusy }
        MainQueue.settle()
    }
}
