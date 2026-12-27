import AppKit
import XCTest
@testable import Steno

/// Diktierbefehle im ganzen Ablauf: vom gesprochenen Text bis zum Einfügen und Zurücknehmen.
final class DictationCommandFlowTests: XCTestCase {
    private var microphone: SilentMicrophone!
    private var whisper: PromptedTranscriber!
    private var history: HistoryStore!
    private var folder: URL!
    private var dictation: Dictation!
    private var commands = true
    private var polishes = false
    private var canType = true
    private var before: String? = ""
    private var app: NSRunningApplication? = .current
    private var pasted: [String] = []
    private var takenBack: [(text: String, kept: String)] = []
    private var takesBack = true
    /// Die App antwortet erst, wenn der Test es will.
    private var slow = false
    private var waiting: [() -> Void] = []
    private var returns = 0
    private var sent: [Bool] = []
    private var time: TimeInterval = 1_000
    private var savedLanguage: String?

    override func setUp() {
        continueAfterFailure = false
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("steno-tests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        savedLanguage = Settings.language
        Settings.language = "de"
        microphone = SilentMicrophone()
        whisper = PromptedTranscriber()
        history = HistoryStore(file: folder.appendingPathComponent("verlauf.json"), retentionDays: 7)
        var output = Dictation.Output()
        output.inspect = { [unowned self] probe, done in
            let target = TextInsertion.Target(canType: probe && self.canType, characterBefore: self.before, app: self.app)
            if self.slow { self.waiting.append { done(target) } } else { done(target) }
        }
        output.paste = { [unowned self] text, _, send, _, done in
            self.pasted.append(text)
            self.sent.append(send)
            done(send)
        }
        output.copy = { _ in }
        output.isSecure = { false }
        output.isAway = { false }
        output.autoInsert = { true }
        output.play = { _ in }
        output.receiver = { TextInsertion.Receiver(.current) }
        output.pressReturn = { [unowned self] _ in self.returns += 1 }
        output.vocabulary = { Vocabulary(words: [], replacements: []) }
        output.commands = { [unowned self] in self.commands }
        output.polish = DictationPolish(model: nil, isOn: { [unowned self] in self.polishes })
        output.takeBack = { [unowned self] text, kept, _, done in
            self.takenBack.append((text, kept))
            done(self.takesBack)
        }
        dictation = Dictation(microphone: microphone, media: nil, history: history, output: output)
        dictation.transcriber = whisper
    }

    override func tearDown() {
        Settings.language = savedLanguage
        dictation.overlay.hide()
        history.flush()
        try? FileManager.default.removeItem(at: folder)
    }

    func testCommandsAreCarriedOut() {
        dictate("Hallo Peter, neue Zeile, danke für deine Nachricht.")
        XCTAssertEqual(pasted, ["Hallo Peter,\ndanke für deine Nachricht."])
        XCTAssertEqual(history.entries.map(\.text), ["Hallo Peter,\ndanke für deine Nachricht."])
    }

    func testSwitchedOffEverythingStaysText() {
        commands = false
        dictate("Hallo Peter, neue Zeile, danke für deine Nachricht.")
        dictate("Streich das.")
        XCTAssertEqual(pasted, ["Hallo Peter, neue Zeile, danke für deine Nachricht.", "Streich das."])
        XCTAssertTrue(takenBack.isEmpty)
    }

    func testABreakAloneIsNoDictation() {
        dictate("Erster Satz.")
        before = "."
        dictate("Neuer Absatz.")
        XCTAssertEqual(pasted, ["Erster Satz.", "\n\n"], "ohne Leerzeichen davor")
        XCTAssertEqual(history.entries.map(\.text), ["Erster Satz."])
        XCTAssertEqual(dictation.lastText, "Erster Satz.")
    }

    func testAListItemNeedsNoSecondBreak() {
        before = "\n"
        dictate("Neuer Punkt, Milch.")
        before = "h"
        dictate("Neuer Punkt, Eier.")
        XCTAssertEqual(pasted, ["- Milch", "\n- Eier"])
    }

    /// Erst die Befehle, dann das Glätten: Umbrüche und Aufzählungen bleiben, und „Streich das“ kommt an, wie es gesagt wurde.
    func testCommandsComeBeforePolishing() {
        polishes = true
        dictate("Hallo Peter, neue Zeile, wir kommen am am Freitag.")
        MainQueue.wait { self.pasted.count == 1 }
        XCTAssertEqual(pasted, ["Hallo Peter,\nwir kommen am Freitag."])
        XCTAssertEqual(history.entries.first?.original, "Hallo Peter,\nwir kommen am am Freitag.")
        dictate("Streich das.")
        MainQueue.wait { self.takenBack.count == 1 }
        XCTAssertEqual(takenBack.last?.text, "Hallo Peter,\nwir kommen am Freitag.")
        XCTAssertEqual(takenBack.last?.kept, "")
        XCTAssertEqual(pasted.count, 1)
        dictate("Neuer Punkt, äh, Milch. Neuer Punkt, Eier und und Brot.")
        MainQueue.wait { self.pasted.count == 2 }
        XCTAssertEqual(pasted.last, "- Milch\n- Eier und Brot")
        // Beim Diktieren gestrichen: Der Verlauf zeigt den fertigen Text und behält den ganzen Wortlaut.
        dictate("Wir treffen uns ähm um drei. Streich das. Wir treffen uns um um vier.")
        MainQueue.wait { self.pasted.count == 3 }
        XCTAssertEqual(history.entries.first?.text, pasted.last)
        XCTAssertEqual(history.entries.first?.original, "Wir treffen uns ähm um drei. Streich das. Wir treffen uns um um vier.")
    }

    func testDeletingThePreviousDictation() {
        dictate("Eins ist gut. Zwei ist besser.")
        dictate("Streich den letzten Satz.")
        XCTAssertEqual(takenBack.last?.text, "Eins ist gut. Zwei ist besser.")
        XCTAssertEqual(takenBack.last?.kept, "Eins ist gut.")
        dictate("Streich das.")
        XCTAssertEqual(takenBack.last?.text, "Eins ist gut.")
        XCTAssertEqual(takenBack.last?.kept, "")
        XCTAssertEqual(pasted.count, 1)
        XCTAssertEqual(history.entries.map(\.text), ["Eins ist gut. Zwei ist besser."], "im Verlauf bleibt es stehen")
        dictate("Streich das.")
        XCTAssertEqual(takenBack.count, 2, "mehr ist nicht da")
        XCTAssertEqual(pasted.count, 1)
        dictation.handle(.pasteLast)
        XCTAssertEqual(pasted.last, "Eins ist gut. Zwei ist besser.", "⌃⌥V holt Gestrichenes zurück")
    }

    /// „Streich das“ mit Return beendet: Das Return hätte abgeschickt, was weg sollte.
    func testReturnNeverSendsWhatShouldBeDeleted() {
        dictate("Eins ist gut.")
        for works in [false, true] {
            takesBack = works
            start()
            dictation.handle(.send)
            whisper.finish("Streich das.")
        }
        XCTAssertEqual(returns, 0)
        XCTAssertEqual(sent, [false])
    }

    /// Das alte Diktat steht noch da: Return schickte beides ab.
    func testReturnIsDroppedWhenTakingBackFails() {
        dictate("Wir treffen uns um drei.")
        takesBack = false
        start()
        dictation.handle(.send)
        whisper.finish("Streich das. Wir treffen uns um vier.")
        XCTAssertEqual(pasted.last, "Streich das. Wir treffen uns um vier.")
        XCTAssertEqual(sent, [false, false])
        // Ein normaler Satz wird dagegen abgeschickt.
        start()
        dictation.handle(.send)
        whisper.finish("Streich das, der Kunde will es nicht.")
        XCTAssertEqual(sent, [false, false, true])
    }

    func testReturnSendsTheCorrection() {
        dictate("Um drei.")
        start()
        dictation.handle(.send)
        whisper.finish("Streich das. Wir treffen uns um vier.")
        XCTAssertEqual(pasted.last, "Wir treffen uns um vier.")
        XCTAssertEqual(sent, [false, true])
        dictate("Streich das.")
        XCTAssertEqual(takenBack.count, 1, "abgeschickt ist abgeschickt")
    }

    func testCorrectingInOneBreath() {
        dictate("Wir treffen uns um drei.")
        dictate("Streich das. Wir treffen uns um vier.")
        XCTAssertEqual(takenBack.count, 1)
        XCTAssertEqual(pasted, ["Wir treffen uns um drei.", "Wir treffen uns um vier."])
    }

    /// Nach einem Komma ist es oft ein normaler Satz: Dann bleibt das vorige Diktat stehen.
    func testOnlyACorrectionTakesBackAfterAComma() {
        dictate("Wir treffen uns um drei.")
        dictate("Streich das, der Kunde will es nicht.")
        XCTAssertTrue(takenBack.isEmpty)
        XCTAssertEqual(pasted.last, "Streich das, der Kunde will es nicht.")
        dictate("Wir treffen uns um drei.")
        dictate("Streich das, wir treffen uns um vier.")
        XCTAssertEqual(takenBack.count, 1)
        XCTAssertEqual(pasted.last, "Wir treffen uns um vier.")
    }

    /// Wer nach einem langen Diktat nur den letzten Satz berichtigt, behält den Rest.
    func testACorrectionKeepsTheSentencesBefore() {
        dictate("Hallo Peter. Die Rechnung kommt am Montag. Wir treffen uns um drei.")
        dictate("Streich das, wir treffen uns um vier.")
        XCTAssertEqual(takenBack.last?.kept, "Hallo Peter. Die Rechnung kommt am Montag.")
        XCTAssertEqual(pasted.last, "Wir treffen uns um vier.")
    }

    /// Das letzte Diktat wurde nur gezeigt: „Streich das“ darf nicht das davor treffen.
    func testOnlyTheLatestDictationIsMeant() {
        dictate("Eins ist gut.")
        canType = false
        dictate("Zwei ist gut.")
        canType = true
        dictate("Streich das.")
        XCTAssertTrue(takenBack.isEmpty)
        XCTAssertEqual(pasted, ["Eins ist gut."])
    }

    /// Zwei Ergebnisse ohne Text, die App antwortet langsam: Jedes behält seinen Wortlaut.
    func testStruckAndEmptyResultsStayApart() {
        slow = true
        start()
        dictation.handle(.send)
        whisper.finish("Alles falsch. Streich das.")
        dictate("")
        waiting.forEach { $0() }
        MainQueue.settle()
        XCTAssertEqual(returns, 0)
        XCTAssertEqual(history.entries.map(\.text), ["Alles falsch. Streich das."])
    }

    func testTheHistoryKeepsWhatWasStruckAfterTakingBack() {
        dictate("Eins ist gut.")
        dictate("Streich das. Wir kommen um drei. Streich das.")
        XCTAssertEqual(takenBack.count, 1)
        XCTAssertEqual(history.entries.first?.text, "Streich das. Wir kommen um drei. Streich das.")
        dictate("Zwei ist gut.")
        dictate("Streich das. Eins kommt. Streich das. Neuer Absatz.")
        XCTAssertEqual(history.entries.filter { $0.text.contains("Eins kommt") }.count, 1)
    }

    /// Ohne voriges Diktat ist es ein normaler Satz – samt Return. Ein bloßer Umbruch dahinter schreibt dagegen nichts.
    func testWithNothingToTakeBackItIsText() {
        start()
        dictation.handle(.send)
        whisper.finish("Streich das. Der Kunde will es nicht.")
        XCTAssertEqual(pasted, ["Streich das. Der Kunde will es nicht."])
        XCTAssertEqual(sent, [true])
        dictate("Streich das. Neue Zeile.")
        XCTAssertEqual(pasted.count, 1)
        // Jetzt gab es schon eins: Der Befehl selbst darf nicht verschickt werden.
        start()
        dictation.handle(.send)
        whisper.finish("Streich das. Wir treffen uns um vier.")
        XCTAssertEqual(sent, [true, false])
    }

    /// Was beim Diktieren gestrichen wurde, steht noch im Verlauf – falls es doch kein Befehl war.
    func testTheHistoryKeepsWhatWasStruck() {
        dictate("Folie 4 ist überflüssig. Streich das. Folie 5 ist gut.")
        XCTAssertEqual(pasted, ["Folie 5 ist gut."])
        XCTAssertEqual(history.entries.map(\.text), ["Folie 5 ist gut."])
        XCTAssertEqual(history.entries.first?.original, "Folie 4 ist überflüssig. Streich das. Folie 5 ist gut.")
        start()
        dictation.handle(.send)
        whisper.finish("Alles falsch. Streich das.")
        XCTAssertEqual(pasted.count, 1)
        XCTAssertEqual(returns, 0, "abgeschickt würde, was vorher im Feld stand")
        XCTAssertEqual(history.entries.first?.text, "Alles falsch. Streich das.")
        dictate("")
        XCTAssertEqual(history.entries.count, 2)
    }

    /// Das Feld hat sich verändert oder ist ein anderes: Es bleibt unberührt, und der Satz wird geschrieben, wie er kam.
    func testAChangedFieldIsLeftAlone() {
        dictate("Der Entwurf ist da.")
        takesBack = false
        dictate("Streich den letzten Satz. Er ist überflüssig.")
        XCTAssertEqual(pasted.last, "Streich den letzten Satz. Er ist überflüssig.")
        dictate("Streich das.")
        XCTAssertEqual(pasted.count, 2)
    }

    func testAnotherAppIsNeverTouched() throws {
        dictate("Eins ist gut.")
        app = try XCTUnwrap(NSWorkspace.shared.runningApplications.first { $0 != .current })
        dictate("Streich das.")
        XCTAssertTrue(takenBack.isEmpty)
        XCTAssertEqual(pasted.count, 1)
    }

    func testClearingTheHistoryForgetsWhatCouldBeDeleted() {
        dictate("Eins ist gut.")
        dictation.forgetLast()
        dictate("Streich das.")
        XCTAssertTrue(takenBack.isEmpty)
    }

    func testNothingToTypeInto() {
        canType = false
        dictate("Neuer Absatz.")
        dictate("Streich das.")
        XCTAssertTrue(pasted.isEmpty)
        XCTAssertTrue(history.entries.isEmpty)
        dictate("Alles gut, neuer Absatz.")
        MainQueue.settle()
        XCTAssertEqual(dictation.overlay.model.state, .result("Alles gut"))
    }

    func testBusyWhileRecordingAndTranscribing() {
        XCTAssertFalse(dictation.isBusy)
        start()
        XCTAssertTrue(dictation.isBusy)
        stop()
        XCTAssertTrue(dictation.isBusy)
        whisper.finish("Fertig")
        XCTAssertTrue(dictation.isBusy, "der Text ist noch auf dem Weg ins Feld")
        MainQueue.wait { !self.dictation.isBusy }
        XCTAssertFalse(dictation.isBusy)
    }

    // MARK: Hilfen

    private func dictate(_ text: String) {
        start()
        stop()
        whisper.finish(text)
    }

    private func start() {
        tap()
        time += 0.1
        tap()
        microphone.samples = TestAudio.speech(1)
        MainQueue.spin(0.35)
    }

    private func stop() {
        time += 5
        tap()
    }

    private func tap() {
        dictation.handle(.down(time))
        dictation.handle(.up(time + 0.05))
    }
}
