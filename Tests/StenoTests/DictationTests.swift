import AppKit
import XCTest
@testable import Steno

/// Diktate, die unterbrochen werden – mit Attrappen für Mikrofon, Whisper und Einfügen: Nichts wird aufgenommen, nichts
/// landet in einer anderen App, und der echte Verlauf bleibt unberührt.
final class DictationTests: XCTestCase {
    private var microphone: FakeMicrophone!
    private var whisper: FakeTranscriber!
    private var folder: URL!
    private var history: HistoryStore!
    private var dictation: Dictation!
    private var canType = true
    private var locked = false
    private var pasted: [(text: String, send: Bool)] = []
    private var copied: [String] = []
    private var returns = 0
    /// Beim Einfügen hat inzwischen eine andere App die Tastatur.
    private var misses = false
    /// Hält die Antwort, wohin der Text geht, zurück, bis der Test `answer` aufruft.
    private var delaysAnswer = false
    private var answer: (() -> Void)?
    /// Genauso für das Einfügen selbst, das in Wirklichkeit einen Moment dauert.
    private var delaysPaste = false
    private var finishPaste: (() -> Void)?
    private var time: TimeInterval = 1_000
    private var autoInsert = true
    private var polish = DictationPolish(model: nil, isOn: { false })
    private var liveText = false

    override func setUp() {
        continueAfterFailure = false
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("steno-tests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        makeDictation(retentionDays: 7)
    }

    override func tearDown() {
        dictation.overlay.hide()
        TextInsertion.isPaused = false
        history.flush()
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: Sperren

    func testLockingKeepsWhatWasSaid() {
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        dictation.pauseForSystemEvent()
        XCTAssertFalse(microphone.isRunning, "am Sperrbildschirm wird nicht zugehört")
        XCTAssertEqual(whisper.waiting.count, 1)
        whisper.finish("Bis zum Sperren")
        XCTAssertEqual(history.entries.map(\.text), ["Bis zum Sperren"])
        XCTAssertTrue(pasted.isEmpty, "nie in den Sperrbildschirm tippen")
        XCTAssertTrue(copied.isEmpty)
        XCTAssertNotEqual(dictation.overlay.model.state, .result("Bis zum Sperren"), "erst nach dem Entsperren")

        dictation.resumeAfterSystemEvent(unlocked: true)
        XCTAssertEqual(overlayAfterAnimation(), .result("Bis zum Sperren"))
        XCTAssertTrue(pasted.isEmpty)
    }

    /// „Nicht speichern“ heißt: nichts im Verlauf und keine Datei – der Text wartet nur im Speicher auf das Entsperren.
    func testLockingWithoutHistoryKeepsTheTextOnlyInMemory() {
        makeDictation(retentionDays: 0)
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        dictation.pauseForSystemEvent()
        whisper.finish("Geheim")
        XCTAssertTrue(history.entries.isEmpty)
        history.flush()
        XCTAssertFalse(FileManager.default.fileExists(atPath: historyFile.path))
        dictation.resumeAfterSystemEvent(unlocked: true)
        XCTAssertEqual(overlayAfterAnimation(), .result("Geheim"))
    }

    /// Beim Zuklappen melden sich Bildschirm, Sperre und Ruhezustand kurz nacheinander.
    func testSeveralSystemEventsEndTheRecordingOnce() {
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        for _ in 0..<3 { dictation.pauseForSystemEvent() }
        XCTAssertEqual(whisper.waiting.count, 1)
    }

    func testWakingUpToTheLockScreenIsNotUnlocking() {
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        dictation.pauseForSystemEvent()
        whisper.finish("Text")
        locked = true
        dictation.resumeAfterSystemEvent()
        XCTAssertTrue(TextInsertion.isPaused)
        startHandsFree()
        XCTAssertFalse(microphone.isRunning)
        locked = false
        dictation.resumeAfterSystemEvent()
        XCTAssertFalse(TextInsertion.isPaused)
        XCTAssertEqual(overlayAfterAnimation(), .result("Text"))
    }

    /// Kommt die Meldung vom Entsperren nie an, darf Steno nicht für immer stumm bleiben.
    func testDictatingAgainNoticesAMissedUnlock() {
        dictation.pauseForSystemEvent()
        startHandsFree()
        XCTAssertTrue(microphone.isRunning)
        XCTAssertFalse(TextInsertion.isPaused)
    }

    /// Losgelassen und gleich gesperrt: Der Text ist noch bei Whisper.
    func testTextThatArrivesWhileLockedIsNotPasted() {
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        spin(0.35)
        tap()
        XCTAssertEqual(whisper.waiting.count, 1)
        dictation.pauseForSystemEvent()
        whisper.finish("Kurz vor dem Sperren")
        XCTAssertTrue(pasted.isEmpty)
        XCTAssertEqual(history.entries.map(\.text), ["Kurz vor dem Sperren"])
        dictation.resumeAfterSystemEvent(unlocked: true)
        XCTAssertEqual(overlayAfterAnimation(), .result("Kurz vor dem Sperren"))
    }

    func testTextReleasedBeforeAShortLockIsShownNotPasted() {
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        spin(0.35)
        tap()
        dictation.pauseForSystemEvent()
        dictation.resumeAfterSystemEvent(unlocked: true)
        whisper.finish("Dazwischen gesperrt")
        XCTAssertTrue(pasted.isEmpty)
        XCTAssertEqual(overlayAfterAnimation(), .result("Dazwischen gesperrt"))
    }

    /// Der Text von vor dem Sperren gehört nicht in das Feld, in das danach diktiert wird.
    func testALockedTextIsNotPastedWithTheNextDictation() {
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        dictation.pauseForSystemEvent()
        dictation.resumeAfterSystemEvent(unlocked: true)
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        whisper.finish("Vor dem Sperren")
        XCTAssertTrue(dictation.overlay.isShowingRecording, "die laufende Aufnahme behält ihre Anzeige")
        spin(0.35)
        tap()
        whisper.finish("Danach")
        XCTAssertEqual(pasted.map(\.text), ["Danach"])
        XCTAssertEqual(overlayAfterAnimation(), .result("Vor dem Sperren"))
        XCTAssertEqual(history.entries.map(\.text), ["Danach", "Vor dem Sperren"])
    }

    /// Ohne Meldung vom Entsperren und ohne Verlauf wäre der Text sonst weg.
    func testAMissedUnlockStillShowsTheWaitingTextAfterTheNextDictation() {
        makeDictation(retentionDays: 0)
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        dictation.pauseForSystemEvent()
        whisper.finish("Wartet")
        startHandsFree()
        XCTAssertTrue(microphone.isRunning)
        microphone.samples = TestAudio.speech(2)
        spin(0.35)
        tap()
        whisper.finish("Neu")
        XCTAssertEqual(pasted.map(\.text), ["Neu"])
        XCTAssertEqual(overlayAfterAnimation(), .result("Wartet"))
    }

    /// Dasselbe, wenn das nächste Diktat kein Textfeld findet: Beide Texte sind zu sehen.
    func testALockedTextAppearsWithTheNextOneThatIsOnlyShown() {
        autoInsert = false
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        dictation.pauseForSystemEvent()
        dictation.resumeAfterSystemEvent(unlocked: true)
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        whisper.finish("Vor dem Sperren")
        spin(0.35)
        tap()
        whisper.finish("Danach")
        XCTAssertEqual(overlayAfterAnimation(), .result("Vor dem Sperren\nDanach"))
        XCTAssertEqual(copied, ["Danach"], "in der Zwischenablage liegt nur das neue Diktat")
    }

    /// Beim Einfügen kommt eine andere App nach vorn: Dann sind beide Texte zu sehen, keiner geht verloren.
    func testALockedTextSurvivesAMissedPaste() {
        makeDictation(retentionDays: 0)
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        dictation.pauseForSystemEvent()
        dictation.resumeAfterSystemEvent(unlocked: true)
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        whisper.finish("Vor dem Sperren")
        spin(0.35)
        tap()
        misses = true
        whisper.finish("Danach")
        XCTAssertEqual(overlayAfterAnimation(), .result("Vor dem Sperren\nDanach"))
    }

    /// Eine hängende App verzögert die Antwort, wohin der Text geht – dazwischen wurde gesperrt und entsperrt.
    func testLockingWhileTheTargetIsLookedUpPreventsPasting() {
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        spin(0.35)
        tap()
        delaysAnswer = true
        whisper.finish("Zu spät")
        dictation.pauseForSystemEvent()
        dictation.resumeAfterSystemEvent(unlocked: true)
        answer?()
        XCTAssertTrue(pasted.isEmpty)
        XCTAssertEqual(overlayAfterAnimation(), .result("Zu spät"))
        XCTAssertEqual(history.entries.count, 1)
    }

    /// Gesperrt und sofort entsperrt: Wo der Cursor jetzt steht, weiß niemand.
    func testTextOfALockedRecordingIsShownEvenIfItArrivesAfterUnlocking() {
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        dictation.pauseForSystemEvent()
        dictation.resumeAfterSystemEvent(unlocked: true)
        whisper.finish("Später fertig")
        XCTAssertTrue(pasted.isEmpty)
        XCTAssertEqual(overlayAfterAnimation(), .result("Später fertig"))
    }

    func testLockingRightAfterTheStartLeavesNothing() {
        startHandsFree()
        microphone.samples = [0.1, 0.1]
        dictation.pauseForSystemEvent()
        XCTAssertFalse(microphone.isRunning)
        XCTAssertTrue(whisper.waiting.isEmpty)
        XCTAssertTrue(history.entries.isEmpty)
    }

    func testClearingTheHistoryAlsoForgetsATextWaitingForTheUnlock() {
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        dictation.pauseForSystemEvent()
        whisper.finish("Weg damit")
        history.deleteAll()
        dictation.resumeAfterSystemEvent(unlocked: true)
        XCTAssertNotEqual(overlayAfterAnimation(), .result("Weg damit"))
        XCTAssertNil(dictation.lastText)
    }

    // MARK: Mikrofon fällt aus

    func testALostMicrophoneStillDeliversWhatWasSaid() {
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        microphone.onFailure?(Microphone.Failure.noInput)
        XCTAssertFalse(microphone.isRunning)
        whisper.finish("Bis zum Ausfall")
        XCTAssertEqual(pasted.map(\.text), ["Bis zum Ausfall"])
        XCTAssertEqual(history.entries.map(\.text), ["Bis zum Ausfall"])
        guard case .message = overlayAfterAnimation() else { return XCTFail("der Ausfall wird gemeldet") }
    }

    /// Wer schon Return gedrückt hat, wollte den ganzen Text abschicken, nicht den Anfang.
    func testATruncatedTextIsNotSent() {
        startHolding()
        dictation.handle(.send)
        microphone.samples = TestAudio.speech(2)
        microphone.onFailure?(Microphone.Failure.noInput)
        whisper.finish("Nur der Anfang")
        XCTAssertEqual(pasted.map(\.send), [false])
    }

    /// Dasselbe, wenn man selbst beendet, bevor Steno das Mikrofon aufgibt – oder nachdem ein anderes einsprang.
    func testATextWithAHoleIsPastedButNotSent() {
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        microphone.isIncomplete = true
        spin(0.35)
        dictation.handle(.send)
        whisper.finish("Mit Lücke")
        XCTAssertEqual(pasted.map(\.text), ["Mit Lücke"])
        XCTAssertEqual(pasted.map(\.send), [false])
        XCTAssertEqual(returns, 0)
        guard case .message = overlayAfterAnimation() else { return XCTFail("die Lücke wird gemeldet") }
    }

    func testACompleteTextIsSent() {
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        spin(0.35)
        dictation.handle(.send)
        whisper.finish("Vollständig")
        XCTAssertEqual(pasted.map(\.send), [true])
    }

    /// Return kam an, als das Mikrofon schon aufgegeben war.
    func testALateReturnDoesNotSendATruncatedText() {
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        microphone.onFailure?(Microphone.Failure.noInput)
        dictation.handle(.send)
        whisper.finish("Nur der Anfang")
        XCTAssertEqual(pasted.map(\.send), [false])
    }

    /// Wer nur kopieren lässt oder kein Textfeld offen hat, erfährt den Ausfall auch – und sieht danach den Text.
    func testWithoutATextFieldTheNoteComesFirstAndThenTheText() {
        canType = false
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        microphone.onFailure?(Microphone.Failure.noInput)
        whisper.finish("Bis zum Ausfall")
        guard case .message = overlayAfterAnimation() else { return XCTFail("der Ausfall wird gemeldet") }
        waitForOverlay(.result("Bis zum Ausfall"))
    }

    /// Kommt der unvollständige Text erst während des nächsten Diktats, darf er nicht mit diesem abgeschickt werden.
    func testATruncatedTextIsNotSentWithTheNextDictation() {
        canType = false
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        microphone.onFailure?(Microphone.Failure.noInput)
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        whisper.finish("Nur der Anfang")
        canType = true
        spin(0.35)
        dictation.handle(.send)
        whisper.finish("Vollständig")
        XCTAssertEqual(pasted.map(\.text), ["Vollständig"])
        XCTAssertEqual(pasted.map(\.send), [true])
        XCTAssertEqual(overlayAfterAnimation(), .result("Nur der Anfang"))
    }

    /// Dasselbe mit dem Cursor schon im Feld: Eingefügt ginge er mit dem Return des laufenden Diktats hinaus.
    func testATruncatedTextIsNotPastedDuringTheNextDictation() {
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        microphone.onFailure?(Microphone.Failure.noInput)
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        whisper.finish("Nur der Anfang")
        XCTAssertTrue(pasted.isEmpty)
        spin(0.35)
        dictation.handle(.send)
        whisper.finish("Vollständig")
        XCTAssertEqual(pasted.map(\.text), ["Vollständig"])
        XCTAssertEqual(pasted.map(\.send), [true])
        XCTAssertEqual(overlayAfterAnimation(), .result("Nur der Anfang"))
        XCTAssertEqual(history.entries.map(\.text), ["Vollständig", "Nur der Anfang"])
    }

    /// Auch dann nicht, wenn das nächste Diktat schon mit Return beendet ist und nur noch umgewandelt wird.
    func testATruncatedTextIsNotPastedBeforeOneThatIsAboutToBeSent() {
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        microphone.onFailure?(Microphone.Failure.noInput)
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        spin(0.35)
        dictation.handle(.send)
        whisper.finish("Nur der Anfang")
        XCTAssertTrue(pasted.isEmpty)
        guard case .message = overlayAfterAnimation() else { return XCTFail("der Ausfall wird gemeldet") }
        whisper.finish("Vollständig")
        XCTAssertEqual(pasted.map(\.text), ["Vollständig"])
        XCTAssertEqual(pasted.map(\.send), [true])
        XCTAssertEqual(overlayAfterAnimation(), .result("Nur der Anfang"))
    }

    /// Eine hängende App antwortet erst, wenn das nächste Diktat schon eingefügt ist.
    func testATruncatedTextIsNotPastedWhenTheAnswerComesLate() {
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        microphone.onFailure?(Microphone.Failure.noInput)
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        spin(0.35)
        dictation.handle(.send)
        delaysAnswer = true
        whisper.finish("Nur der Anfang")
        delaysAnswer = false
        whisper.finish("Vollständig")
        answer?()
        XCTAssertEqual(pasted.map(\.text), ["Vollständig"])
        waitForOverlay(.result("Nur der Anfang"))
    }

    /// Umgekehrt genauso: Ein Text von davor wird nicht mit einem unvollständigen zusammen eingefügt.
    func testATruncatedTextIsNotPastedWithAnEarlierOne() {
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        spin(0.35)
        tap()
        time += 5
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        microphone.isIncomplete = true
        canType = false
        whisper.finish("Ohne Feld")
        canType = true
        spin(0.35)
        dictation.handle(.send)
        whisper.finish("Mit Lücke")
        XCTAssertEqual(pasted.map(\.text), ["Mit Lücke"])
        waitForOverlay(.result("Ohne Feld"))
    }

    /// Nur kopieren: Nach der Meldung darf der Text nicht noch einmal in die Zwischenablage – dort kann schon anderes liegen.
    func testATruncatedTextIsCopiedOnlyOnce() {
        autoInsert = false
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        microphone.onFailure?(Microphone.Failure.noInput)
        whisper.finish("Bis zum Ausfall")
        waitForOverlay(.result("Bis zum Ausfall"))
        XCTAssertEqual(copied, ["Bis zum Ausfall"])
    }

    /// Esc und Fortsetzen ändern nichts daran, dass davor ein Stück fehlt.
    func testResumingKeepsTheHoleInMind() {
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        microphone.isIncomplete = true
        spin(1.1)
        dictation.handle(.escape)
        microphone.isIncomplete = false
        startHandsFree()
        microphone.samples = TestAudio.speech(1)
        dictation.handle(.send)
        whisper.finish("Mit Lücke")
        XCTAssertEqual(pasted.map(\.send), [false])
    }

    func testAMicrophoneThatNeverStartedOnlyShowsAMessage() {
        startHandsFree()
        microphone.onFailure?(Microphone.Failure.noInput)
        XCTAssertFalse(microphone.isRunning)
        XCTAssertTrue(whisper.waiting.isEmpty)
        guard case .message = overlayAfterAnimation() else { return XCTFail("der Ausfall wird gemeldet") }
    }

    /// Fällt das Mikrofon in der kurzen Schonfrist nach dem Loslassen aus, ist der Text schon unterwegs.
    func testALostMicrophoneRightAfterReleasingDeliversOnce() {
        startHolding()
        microphone.samples = TestAudio.speech(4)
        spin(3.1)
        release()
        XCTAssertEqual(whisper.waiting.count, 1)
        microphone.onFailure?(Microphone.Failure.noInput)
        whisper.finish("Ganzer Satz")
        spin(0.7)
        XCTAssertEqual(pasted.map(\.text), ["Ganzer Satz"])
        XCTAssertEqual(history.entries.count, 1)
        XCTAssertTrue(whisper.waiting.isEmpty)
    }

    // MARK: Wartende Texte

    /// Zwei Texte ohne Feld, dann Esc: Beide sind zu sehen und liegen zusammen in der Zwischenablage.
    func testSeveralWaitingTextsAreCopiedTogether() {
        autoInsert = false
        dictateAndStartAgain()
        whisper.finish("Eins")
        spin(0.35)
        tap()
        time += 5
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        whisper.finish("Zwei")
        dictation.handle(.escape)
        XCTAssertEqual(overlayAfterAnimation(), .result("Eins\nZwei"))
        XCTAssertEqual(copied.last, "Eins\nZwei")
    }

    /// ⌃⌥V holt den Text, der ohnehin noch wartet: Er darf danach nicht ein zweites Mal kommen.
    func testAWaitingTextThatIsPastedByHandDoesNotComeTwice() {
        canType = false
        dictateAndStartAgain()
        whisper.finish("Eins")
        canType = true
        dictation.insertAgain("Eins")
        spin(0.35)
        tap()
        whisper.finish("Zwei")
        XCTAssertEqual(pasted.map(\.text.trimmed), ["Eins", "Zwei"])
    }

    /// Auch ohne Textfeld erscheint er nur einmal.
    func testAWaitingTextThatIsAskedForAgainAppearsOnce() {
        canType = false
        dictateAndStartAgain()
        whisper.finish("Eins")
        dictation.insertAgain("Eins")
        canType = true
        spin(0.35)
        tap()
        whisper.finish("Zwei")
        XCTAssertEqual(pasted.map(\.text), ["Zwei"])
        XCTAssertEqual(overlayAfterAnimation(), .result("Eins"))
    }

    /// Esc zeigt beide Arten wartender Texte.
    func testEscapeShowsEverythingThatIsWaiting() {
        dictateAndStartAgain()
        canType = false
        dictation.insertAgain("Von vorhin")
        whisper.finish("Ohne Feld")
        dictation.handle(.escape)
        XCTAssertEqual(overlayAfterAnimation(), .result("Ohne Feld\nVon vorhin"))
        XCTAssertFalse(dictation.overlay.model.copied, "nur einer der beiden liegt in der Zwischenablage")
    }

    /// Esc, während davor noch umgewandelt wird: Der wartende Text kommt mit dem nächsten Ergebnis, statt nur aufzublitzen.
    func testEscapeKeepsAWaitingTextForTheResultStillToCome() {
        canType = false
        for _ in 0..<2 {
            startHandsFree()
            microphone.samples = TestAudio.speech(2)
            spin(0.35)
            tap()
            time += 5
        }
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        whisper.finish("Eins")
        dictation.handle(.escape)
        XCTAssertNotEqual(overlayAfterAnimation(), .result("Eins"))
        whisper.finish("Zwei")
        XCTAssertEqual(overlayAfterAnimation(), .result("Eins\nZwei"))
    }

    /// Zwei Diktate kurz nacheinander ohne Textfeld: Das zweite Ergebnis verdrängt das erste nicht.
    func testTwoResultsWithoutATextFieldAreShownTogether() {
        makeDictation(retentionDays: 0)
        canType = false
        for _ in 0..<2 {
            startHandsFree()
            microphone.samples = TestAudio.speech(2)
            spin(0.35)
            tap()
            time += 5
        }
        whisper.finish("Eins")
        XCTAssertEqual(overlayAfterAnimation(), .working)
        whisper.finish("Zwei")
        XCTAssertEqual(overlayAfterAnimation(), .result("Eins\nZwei"))
    }

    /// Auch wenn das zweite leer bleibt, kommt das erste noch.
    func testAWaitingTextAppearsEvenIfTheLastResultIsEmpty() {
        canType = false
        for _ in 0..<2 {
            startHandsFree()
            microphone.samples = TestAudio.speech(2)
            spin(0.35)
            tap()
            time += 5
        }
        whisper.finish("Eins")
        whisper.finish("")
        XCTAssertEqual(overlayAfterAnimation(), .result("Eins"))
        XCTAssertEqual(history.entries.map(\.text), ["Eins"])
    }

    /// Solange noch umgewandelt wird, ersetzt das nächste Ergebnis die Anzeige – ein unterbrochener Text wartet so lange.
    func testAnInterruptedTextWaitsForTheLastTranscription() {
        makeDictation(retentionDays: 0)
        autoInsert = false
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        dictation.pauseForSystemEvent()
        dictation.resumeAfterSystemEvent(unlocked: true)
        for _ in 0..<2 {
            startHandsFree()
            microphone.samples = TestAudio.speech(2)
            spin(0.35)
            tap()
            time += 5
        }
        whisper.finish("Vor dem Sperren")
        whisper.finish("Eins")
        XCTAssertEqual(overlayAfterAnimation(), .working, "„Eins“ wäre gleich wieder ersetzt")
        whisper.finish("Zwei")
        XCTAssertEqual(overlayAfterAnimation(), .result("Vor dem Sperren\nEins\nZwei"))
        XCTAssertEqual(copied.last, "Eins\nZwei")
    }

    /// Das nächste Diktat beginnt, während noch eingefügt wird: Es behält seine Anzeige, der wartende Text kommt danach.
    func testANewRecordingDuringThePasteKeepsItsDisplay() {
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        dictation.pauseForSystemEvent()
        dictation.resumeAfterSystemEvent(unlocked: true)
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        whisper.finish("Vor dem Sperren")
        spin(0.35)
        tap()
        time += 5
        delaysPaste = true
        whisper.finish("Danach")
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        delaysPaste = false
        finishPaste?()
        waitForOverlay(.recording(handsFree: true))  // die Blase geht einen Augenblick später auf
        spin(0.1)
        XCTAssertEqual(overlayAfterAnimation(), .recording(handsFree: true))
        spin(0.35)
        tap()
        whisper.finish("Zuletzt")
        XCTAssertEqual(pasted.map(\.text.trimmed), ["Danach", "Zuletzt"])
        XCTAssertEqual(overlayAfterAnimation(), .result("Vor dem Sperren"))
    }

    // MARK: Live-Text

    func testTheTextAppearsWhileSpeaking() {
        liveText = true
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        waitFor { self.whisper.previews.count == 1 }
        whisper.finishPreview("Guten Morgen zusammen")
        XCTAssertEqual(dictation.overlay.model.liveText, LiveText(tentative: "Guten Morgen zusammen"))
        microphone.samples = TestAudio.speech(3)
        waitFor { self.whisper.previews.count == 2 }
        whisper.finishPreview("Guten Morgen zusammen, hier kommt der Plan")
        XCTAssertEqual(dictation.overlay.model.liveText, LiveText(confirmed: "Guten Morgen", tentative: "zusammen, hier kommt der Plan"))
        XCTAssertTrue(pasted.isEmpty, "der Live-Text ist nur zum Mitlesen")
        XCTAssertTrue(history.entries.isEmpty)
    }

    func testReleasingDoesNotWaitForTheLiveText() {
        liveText = true
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        waitFor { self.whisper.previews.count == 1 }
        spin(0.1)
        tap()
        XCTAssertTrue(whisper.previews[0].cancellation.isCancelled)
        whisper.finishPreview("Zu spät")
        XCTAssertTrue(dictation.overlay.model.liveText.isEmpty)
        whisper.finish("Fertig")
        XCTAssertEqual(pasted.map(\.text), ["Fertig"])
        spin(0.7)
        XCTAssertEqual(whisper.previews.count, 1, "nach der Aufnahme wird nicht weiter mitgeschrieben")
    }

    func testWithoutNewSoundNothingIsTranscribedAgain() {
        liveText = true
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        waitFor { self.whisper.previews.count == 1 }
        whisper.finishPreview("Text")
        spin(1)
        XCTAssertEqual(whisper.previews.count, 1)
    }

    /// Ein langsames Modell soll den fertigen Text nicht aufhalten, und ein stehen gebliebener Text verwirrt nur.
    func testASlowModelShowsNoLiveText() {
        liveText = true
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        waitFor { self.whisper.previews.count == 1 }
        whisper.finishPreview("Langsam", after: 1.6)
        XCTAssertTrue(dictation.overlay.model.liveText.isEmpty)
        microphone.samples = TestAudio.speech(4)
        waitFor { self.whisper.previews.count == 2 }
        XCTAssertTrue(whisper.previews[1].finishedOnly, "nur noch vorarbeiten")
        whisper.finishPreview("Langsam geht es weiter")
        XCTAssertTrue(dictation.overlay.model.liveText.isEmpty)
    }

    /// Auch ohne Anzeige wird vorgearbeitet, damit lange Diktate schnell fertig sind.
    func testTheLiveTextCanBeSwitchedOff() {
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        waitFor { self.whisper.previews.count == 1 }
        XCTAssertTrue(whisper.previews[0].finishedOnly)
        whisper.finishPreview("Text")
        XCTAssertTrue(dictation.overlay.model.liveText.isEmpty)
    }

    // MARK: Lücken

    func testNothingIsPastedWhenTheModelFails() {
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        spin(0.35)
        tap()
        whisper.finish("…")
        XCTAssertTrue(pasted.isEmpty)
        XCTAssertTrue(history.entries.isEmpty)
    }

    /// Return war für den Text gedacht. Fehlt davon etwas, schickt Steno nichts ab.
    func testATextWithAGapIsNotSent() {
        for text in ["…", "… … …", "Der Anfang … und das Ende"] {
            startHandsFree()
            microphone.samples = TestAudio.speech(2)
            spin(0.35)
            dictation.handle(.send)
            whisper.finish(text)
            spin(0.3)
        }
        XCTAssertEqual(pasted.map(\.text), ["Der Anfang … und das Ende"])
        XCTAssertEqual(pasted.map(\.send), [false])
        XCTAssertEqual(returns, 0)
    }

    // MARK: Loslassen

    /// Wer in einer Pause loslässt, ist fertig: Es wird nicht erst gewartet, ob es weitergeht.
    func testReleasingInAPauseDeliversAtOnce() {
        startHolding()
        spin(3.1)
        microphone.samples = TestAudio.speech(3) + [Float](repeating: 0, count: 8_000)
        release()
        XCTAssertFalse(microphone.isRunning)
        whisper.finish("Fertig")
        XCTAssertEqual(pasted.map(\.text), ["Fertig"])
    }

    /// Mitten im Wort losgelassen und gleich wieder gedrückt: Es bleibt dieselbe Aufnahme, und sie schreibt weiter mit.
    func testReleasingWhileSpeakingAllowsGoingOn() {
        liveText = true
        startHolding()
        microphone.samples = TestAudio.speech(4)
        spin(3.1)
        release()
        XCTAssertTrue(microphone.isRunning)
        let before = whisper.previews.count
        time += 0.1
        dictation.handle(.down(time))
        microphone.samples = TestAudio.speech(5)
        waitFor { self.whisper.previews.count > before }
        XCTAssertTrue(microphone.isRunning)
        XCTAssertTrue(pasted.isEmpty)
    }

    // MARK: Menüleiste

    func testInsertingFromTheMenuPastesOrShows() {
        dictation.insertAgain("Von vorhin")
        XCTAssertEqual(pasted.map(\.text), ["Von vorhin"])
        XCTAssertTrue(history.entries.isEmpty, "kein neues Diktat")
        canType = false
        dictation.insertAgain("Ohne Feld")
        XCTAssertEqual(pasted.count, 1)
        XCTAssertEqual(overlayAfterAnimation(), .result("Ohne Feld"))
    }

    /// Freihändig diktieren und nebenbei einen alten Text holen: Er wird nicht mit dem neuen abgeschickt.
    func testAnOldTextIsNotSentWithTheRunningDictation() {
        startHandsFree()
        canType = false
        dictation.insertAgain("Von vorhin")
        waitForOverlay(.recording(handsFree: true))  // die laufende Aufnahme behält ihre Anzeige
        microphone.samples = TestAudio.speech(2)
        canType = true
        spin(0.35)
        dictation.handle(.send)
        whisper.finish("Neu")
        XCTAssertEqual(pasted.map(\.text), ["Neu"])
        XCTAssertEqual(pasted.map(\.send), [true])
        XCTAssertEqual(overlayAfterAnimation(), .result("Von vorhin"))
    }

    /// ⌥ gehalten und dann auf das Symbol geklickt: Das galt dem Menü.
    func testOpeningTheMenuDropsARecordingThatJustBegan() {
        startHolding()
        microphone.samples = TestAudio.speech(1)
        dictation.menuIsOpen = true
        XCTAssertFalse(microphone.isRunning)
        XCTAssertTrue(whisper.waiting.isEmpty)
        dictation.menuIsOpen = false
        release()
        startHandsFree()
        dictation.menuIsOpen = true
        XCTAssertTrue(microphone.isRunning, "freihändig darf man nebenbei klicken")
    }

    /// Im offenen Menü heißt ⌥ „kopieren“.
    func testTheKeyDoesNotDictateWhileTheMenuIsOpen() {
        dictation.menuIsOpen = true
        dictation.handle(.down(time))
        spin(0.25)
        XCTAssertFalse(microphone.isRunning)
        release()
        startHandsFree()
        XCTAssertFalse(microphone.isRunning, "auch zweimal tippen nicht")
        dictation.menuIsOpen = false
        time += 5
        startHandsFree()
        XCTAssertTrue(microphone.isRunning)
    }

    // MARK: Hilfen

    private var historyFile: URL { folder.appendingPathComponent("verlauf.json") }

    private func makeDictation(retentionDays: Int) {
        microphone = FakeMicrophone()
        whisper = FakeTranscriber()
        history = HistoryStore(file: historyFile, retentionDays: retentionDays)
        var output = Dictation.Output()
        output.inspect = { [unowned self] probe, done in
            let target = TextInsertion.Target(canType: probe && self.canType && !TextInsertion.isPaused, characterBefore: "", app: .current)
            if self.delaysAnswer { self.answer = { done(target) } } else { done(target) }
        }
        output.paste = { [unowned self] text, _, send, missed, pasted in
            guard !self.misses else { return missed() }
            self.pasted.append((text, send))
            if self.delaysPaste { self.finishPaste = { pasted(send) } } else { pasted(send) }
        }
        output.copy = { [unowned self] in self.copied.append($0) }
        output.isSecure = { false }
        output.autoInsert = { [unowned self] in self.autoInsert }
        output.liveText = { [unowned self] in self.liveText }
        output.play = { _ in }
        output.polish = polish
        output.isAway = { [unowned self] in self.locked }
        output.receiver = { TextInsertion.Receiver(.current) }
        output.pressReturn = { [unowned self] _ in self.returns += 1 }
        output.vocabulary = { Vocabulary(words: [], replacements: []) }
        dictation = Dictation(microphone: microphone, media: nil, history: history, output: output)
        dictation.transcriber = whisper
        history.onCleared = { [dictation] in dictation?.forgetLast() }
    }

    private func startHandsFree() {
        tap()
        time += 0.1
        tap()
    }

    /// Ein Diktat, dessen Text noch aussteht, während schon das nächste läuft.
    private func dictateAndStartAgain() {
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
        spin(0.35)
        tap()
        time += 5
        startHandsFree()
        microphone.samples = TestAudio.speech(2)
    }

    private func startHolding() {
        dictation.handle(.down(time))
        let deadline = Date.now.addingTimeInterval(3)
        while !microphone.isRunning, Date.now < deadline { spin(0.02) }  // die Taste zählt erst nach einem Moment
        XCTAssertTrue(microphone.isRunning)
    }

    private func release() {
        time += 5
        dictation.handle(.up(time))
    }

    private func tap() {
        time += 1
        dictation.handle(.down(time))
        time += 0.05
        dictation.handle(.up(time))
        time -= 1
    }

    private func waitFor(file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) {
        let deadline = Date.now.addingTimeInterval(12)
        while !condition(), Date.now < deadline { spin(0.02) }
        XCTAssertTrue(condition(), file: file, line: line)
    }

    private func spin(_ seconds: TimeInterval) { RunLoop.main.run(until: .now + seconds) }

    /// Die Anzeige wechselt manchmal erst im nächsten Bild.
    private func overlayAfterAnimation() -> OverlayModel.State {
        settleMainQueue()
        return dictation.overlay.model.state
    }

    /// Wartet, bis die Anzeige das zeigt – nach einer Meldung kommt der Text erst Sekunden später.
    private func waitForOverlay(_ state: OverlayModel.State, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date.now.addingTimeInterval(8)
        while dictation.overlay.model.state != state, Date.now < deadline { spin(0.05) }
        XCTAssertEqual(dictation.overlay.model.state, state, file: file, line: line)
    }
}

/// Alles, was schon für den Hauptthread ansteht, läuft – auch auf einem ausgelasteten Mac, wo feste Pausen zu kurz wären.
private func settleMainQueue() {
    for _ in 0..<3 {
        var done = false
        DispatchQueue.main.async { done = true }
        while !done { RunLoop.main.run(until: .now + 0.005) }
    }
}

private final class FakeMicrophone: DictationMicrophone {
    var onLevel: ((Float) -> Void)?
    var onListening: (() -> Void)?
    var onFailure: ((Error) -> Void)?
    var samples: [Float] = []
    var isIncomplete = false
    private(set) var isRunning = false

    func startInBackground() { isRunning = true }
    func snapshot() -> [Float] { samples }
    func stop() -> [Float] {
        isRunning = false
        defer { samples = [] }
        return samples
    }
}

/// Hält jede Umwandlung an, bis der Test ihren Text vorgibt.
private final class FakeTranscriber: DictationTranscriber {
    private(set) var waiting: [(String) -> Void] = []

    func transcribe(_ samples: [Float], words: [String], language: String, cancellation: Cancellation?,
                    completion: @escaping (String) -> Void) { waiting.append(completion) }
    func close() {}

    private(set) var previews: [(samples: Int, finishedOnly: Bool, cancellation: Cancellation, done: (String?, TimeInterval) -> Void)] = []

    func preview(_ samples: [Float], words: [String], language: String, finishedOnly: Bool, cancellation: Cancellation,
                 completion: @escaping (String?, TimeInterval) -> Void) {
        previews.append((samples.count, finishedOnly, cancellation, completion))
    }

    func recordingEnded() {}

    func finishPreview(_ text: String?, after seconds: TimeInterval = 0.1) {
        previews.last!.done(text, seconds)
        TextCleanup.queue.sync {}
        settleMainQueue()
    }

    /// Danach läuft noch die Nachbearbeitung im Hintergrund.
    func finish(_ text: String) {
        waiting.removeFirst()(text)
        TextCleanup.queue.sync {}
        settleMainQueue()
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespaces) }
}
