import XCTest
@testable import Steno

final class SegmentsTests: XCTestCase {
    private let window = 14 * 16_000

    func testAShortRecordingStaysWhole() {
        XCTAssertEqual(Segments.split(TestAudio.speech(10), window: window), [0..<160_000])
        XCTAssertEqual(Segments.split([], window: window), [])
    }

    func testALongRecordingIsCutInThePause() {
        let audio = TestAudio.speech(8) + TestAudio.silence(1) + TestAudio.speech(12)
        let segments = Segments.split(audio, window: window)
        XCTAssertEqual(segments.count, 2)
        XCTAssertEqual(Double(segments[0].upperBound) / 16_000, 8.5, accuracy: 0.1)
        XCTAssertEqual(segments[1].upperBound, audio.count)
    }

    /// Nur so lassen sich fertige Abschnitte schon während der Aufnahme umwandeln.
    func testTheCutsStayWhereTheyAreWhileTheRecordingGrows() {
        let audio = (0..<8).flatMap { TestAudio.speech(3 + Double($0 % 3)) + TestAudio.silence(0.4) }
        let all = Segments.split(audio, window: window)
        XCTAssertGreaterThan(all.count, 2)
        for end in stride(from: 16_000, to: audio.count, by: 24_000) {
            let sofar = Segments.split(Array(audio[..<end]), window: window)
            XCTAssertEqual(sofar.dropLast(), all.prefix(sofar.count - 1))
        }
        XCTAssertEqual(all.first?.lowerBound, 0)
        XCTAssertTrue(zip(all, all.dropFirst()).allSatisfy { $0.upperBound == $1.lowerBound })
        XCTAssertTrue(all.allSatisfy { $0.count <= window })
    }

    // MARK: Nahtstellen

    func testAFalseSentenceEndIsRepaired() {
        XCTAssertEqual(Segments.join("die auf den Philippinen.", "Wurden vom Volk gebaut.", seam: "auf den Philippinen wurden vom Volk"),
                       "die auf den Philippinen wurden vom Volk gebaut.")
        XCTAssertEqual(Segments.join("insgesamt 143.", "Unternehmen haben", seam: "Insgesamt 143 Unternehmen."), "insgesamt 143 Unternehmen haben")
    }

    func testARealSentenceEndStays() {
        XCTAssertEqual(Segments.join("Das war gut.", "Danach ging es", seam: "war gut. Danach ging"), "Das war gut. Danach ging es")
    }

    func testAFragmentAtTheCutDisappears() {
        XCTAssertEqual(Segments.join("Das brauchen wir.", "Wer bis Freitag fertig.", seam: "das brauchen wir bis Freitag"), "Das brauchen wir bis Freitag fertig.")
        XCTAssertEqual(Segments.join("hoch in der Natur ab.", "Oder eine Kombination", seam: "in der Natur, oder eine"), "hoch in der Natur, oder eine Kombination")
    }

    /// Steht das Wort am Schnitt auch in der Naht, hat es jemand gesagt – auch wenn dieselben Wörter davor schon vorkamen.
    func testARepeatedWordStays() {
        let seam = "das ist richtig so und manche sagen das ist nicht richtig so"
        XCTAssertEqual(Segments.join("Das ist richtig so und manche sagen das ist.", "Nicht richtig so.", seam: seam), "Das ist richtig so und manche sagen das ist nicht richtig so.")
        XCTAssertEqual(Segments.join("ja ja", "ja das", seam: "ja ja ja das"), "ja ja ja das")
        XCTAssertEqual(Segments.join("das ist sehr", "sehr gut so", seam: "das ist sehr sehr gut so"), "das ist sehr sehr gut so")
    }

    func testAQuotationMarkStays() {
        XCTAssertEqual(Segments.join("Er sagte.", "„Komm mit“ und ging", seam: "er sagte komm mit"), "Er sagte „komm mit“ und ging")
    }

    /// Hört das Modell an der Naht etwas ganz anderes, bleiben die Wörter der Abschnitte.
    func testOtherWordsAreLeftAlone() {
        for seam in [nil, "", "ganz etwas anderes", "gut danke danach ging"] {
            XCTAssertEqual(Segments.join("Das war gut.", "Danach ging es", seam: seam), "Das war gut. Danach ging es")
        }
        XCTAssertEqual(Segments.join("", "Hallo", seam: nil), "Hallo")
        XCTAssertEqual(Segments.join("Hallo", "", seam: "Hallo du"), "Hallo")
    }

    func testTheNeighboursDecideBetweenTwoPlaces() {
        XCTAssertEqual(Segments.join("wenn er ja.", "Und dann kommt", seam: "ja, und nein. Wenn er ja und dann"), "wenn er ja und dann kommt")
    }

    func testOnlySpeechCountsAsVoiced() {
        XCTAssertEqual(Double(Segments.voiced(in: TestAudio.speech(5) + TestAudio.silence(5))) / 16_000, 4, accuracy: 0.7)
        XCTAssertEqual(Segments.voiced(in: TestAudio.silence(5, hum: 0.05)), 0, "gleichmäßiges Rauschen")
        XCTAssertEqual(Segments.voiced(in: []), 0)
    }

    func testAPauseAtTheEndIsNoticed() {
        XCTAssertTrue(Segments.endsInPause(TestAudio.speech(3) + TestAudio.silence(0.4)))
        XCTAssertFalse(Segments.endsInPause(TestAudio.speech(3)))
        XCTAssertFalse(Segments.endsInPause(TestAudio.speech(3) + TestAudio.silence(0.1)))
        XCTAssertFalse(Segments.endsInPause([]))
    }
}

final class TranscriberTests: XCTestCase {
    private let engine = FakeEngine()
    private lazy var transcriber = Transcriber(engine: engine)
    private let long = TestAudio.speech(8) + TestAudio.silence(1) + TestAudio.speech(8) + TestAudio.silence(1) + TestAudio.speech(6)

    /// Was während der Aufnahme schon fertig wurde, muss nach dem Loslassen niemand noch einmal abwarten.
    func testOnlyTheLastSegmentIsLeftAfterTheRecording() {
        for end in stride(from: 16_000, to: long.count, by: 32_000) { _ = preview(Array(long[..<end])) }
        engine.heard = []
        let text = transcribe(long)
        XCTAssertEqual(engine.heard.count, 1)
        engine.heard = []
        transcriber = Transcriber(engine: engine)
        XCTAssertEqual(transcribe(long), text, "ohne Vorarbeit kommt derselbe Text heraus")
        XCTAssertGreaterThan(engine.heard.count, 1)
    }

    func testWorkingAheadSkipsTheOpenSegment() {
        XCTAssertEqual(preview(TestAudio.speech(5), finishedOnly: true), "")
        XCTAssertTrue(engine.heard.isEmpty)
        _ = preview(long, finishedOnly: true)
        engine.heard = []
        _ = transcribe(long)
        XCTAssertEqual(engine.heard.count, 1)
    }

    /// Losgelassen, während ein Abschnitt fertig wird: Der zählt trotzdem.
    func testACancelledPreviewKeepsWhatIsFinished() {
        let cancellation = Cancellation()
        engine.whileTranscribing = { cancellation.cancel() }
        XCTAssertNil(preview(long, cancellation))
        XCTAssertEqual(engine.heard.count, 1)
        engine.whileTranscribing = {}
        let segments = Segments.split(long, window: engine.window).count  // dazu jede Naht dazwischen
        engine.heard = []
        _ = transcribe(long)
        XCTAssertEqual(engine.heard.count, segments + (segments - 1) - 1)
    }

    /// Whisper: Ist nichts vorbereitet, geht es am Stück am schnellsten.
    func testAnUnpreparedRecordingIsReadInOnePass() {
        engine.passCost = 15 * 16_000
        XCTAssertEqual(transcribe(long), "\(long.count)")
        XCTAssertEqual(engine.heard, [long.count])
    }

    func testPreparedSegmentsSaveTheLongPass() {
        engine.passCost = 15 * 16_000
        _ = preview(long, finishedOnly: true)
        engine.heard = []
        _ = transcribe(long)
        XCTAssertFalse(engine.heard.contains(long.count))
        XCTAssertLessThan(engine.heard.reduce(0, +), long.count)
    }

    /// Wer loslässt, wartet nicht auf einen Abschnitt, der am Stück ohnehin mit drankommt.
    func testPreparingStopsWhenTheRecordingEnds() {
        engine.passCost = 15 * 16_000
        let cancellation = Cancellation()
        _ = preview(long, cancellation, finishedOnly: true)
        XCTAssertFalse(engine.cancellations.isEmpty)
        XCTAssertTrue(engine.cancellations.allSatisfy { $0 === cancellation })
    }

    /// Eine Lücke im Text soll man sehen, und gemerkt wird sie nicht.
    func testAFailedSegmentIsVisibleAndTriedAgain() {
        engine.fails = true
        XCTAssertTrue(preview(long)!.contains("…"))
        engine.fails = false
        XCTAssertFalse(transcribe(long).contains("…"))
    }

    /// „Danke“ am Ende einer langen deutschen Aufnahme bleibt deutsch.
    func testTheLanguageIsDetectedOnceAtTheBeginning() {
        _ = preview(long, language: "auto")
        _ = transcribe(long, language: "auto")
        XCTAssertEqual(engine.detected.count, 1)
        XCTAssertEqual(Set(engine.languages), ["erkannt"])
    }

    /// An Stille ist keine Sprache zu erkennen, und das Wort „Sprache“ im Wörterbuch ist nur ein Wort.
    func testTheLanguageComesFromTheFirstSpeech() {
        let silent = TestAudio.silence(Double(engine.window) / 16_000 + 2) + TestAudio.speech(8)
        _ = transcribe(silent, words: ["Sprache"], language: "auto")
        XCTAssertEqual(engine.detected.count, 1)
        XCTAssertGreaterThanOrEqual(engine.loudestDetected, 0.05)
        XCTAssertFalse(transcribe(long, words: ["Sprache"], language: "auto").contains("erkannt"))
    }

    func testWithoutAFinishedSegmentThereIsNothingToPrepare() {
        XCTAssertEqual(preview(TestAudio.speech(5), finishedOnly: true, language: "auto"), "")
        XCTAssertTrue(engine.detected.isEmpty)
    }

    func testAMeetingInBetweenDoesNotCostTheFinishedSegments() {
        _ = preview(long)
        let done = expectation(description: "Meeting")
        transcriber.transcribeBackground(TestAudio.speech(5), words: [], language: "de") { _ in done.fulfill() }
        wait(for: [done], timeout: 5)
        engine.heard = []
        _ = transcribe(long)
        XCTAssertEqual(engine.heard.count, 1)
    }

    /// Andere eigene Wörter, anderer Text: Dann gilt das Fertige nicht mehr.
    func testFinishedSegmentsBelongToTheirWords() {
        _ = preview(long)
        engine.heard = []
        _ = transcribe(long, words: ["Meyer"])
        XCTAssertGreaterThan(engine.heard.count, 1)
    }

    func testACancelledPreviewIsSkipped() {
        let cancellation = Cancellation()
        cancellation.cancel()
        XCTAssertNil(preview(long, cancellation))
        XCTAssertTrue(engine.heard.isEmpty)
    }

    func testAfterClosingNothingIsTranscribed() {
        transcriber.close()
        XCTAssertNil(preview(long))
        XCTAssertEqual(transcribe(long), "")
        XCTAssertTrue(engine.isClosed)
    }

    private func preview(_ samples: [Float], _ cancellation: Cancellation = Cancellation(), finishedOnly: Bool = false, language: String = "de") -> String? {
        let done = expectation(description: "Fassung")
        var result: String?
        transcriber.preview(samples, words: [], language: language, finishedOnly: finishedOnly, cancellation: cancellation) { text, _ in result = text; done.fulfill() }
        wait(for: [done], timeout: 5)
        return result
    }

    private func transcribe(_ samples: [Float], words: [String] = [], language: String = "de") -> String {
        let done = expectation(description: "Text")
        var result = ""
        transcriber.transcribe(samples, words: words, language: language) { result = $0; done.fulfill() }
        wait(for: [done], timeout: 5)
        return result
    }
}

private final class FakeEngine: SpeechEngine {
    let window = 14 * 16_000
    var passCost: Int?
    var heard: [Int] = [], cancellations: [Cancellation?] = []
    var isClosed = false, fails = false
    var whileTranscribing: () -> Void = {}

    func warmUp() {}
    func transcribe(_ samples: [Float], words: [String], language: String, cancellation: Cancellation?) -> String? {
        heard.append(samples.count)
        cancellations.append(cancellation)
        languages.append(language)
        whileTranscribing()
        return fails ? nil : "\(samples.count)"
    }
    var languages: [String] = [], detected: [Int] = [], loudestDetected: Float = 0
    func detectLanguage(of samples: [Float]) -> String {
        detected.append(samples.count)
        loudestDetected = samples.map(abs).max() ?? 0
        return "erkannt"
    }
    func polish(_ text: String, language: String) -> String { text }
    func close() { isClosed = true }
}

private extension Expectation {
    func bonus(for piece: String, after written: String) -> Float { bonus(for: piece, after: beginnings(in: written), isFirst: written.isEmpty) }
}

final class ExpectationTests: XCTestCase {
    func testTheBonusGrowsWithTheWord() {
        let names = Expectation(["Kowalczyk"])
        let first = names.bonus(for: " Ko", after: "Herr"), then = names.bonus(for: "wal", after: "Herr Ko")
        XCTAssertGreaterThan(first, 0)
        XCTAssertGreaterThan(then, first)
        XCTAssertEqual(names.bonus(for: "mm", after: "Herr Ko"), 0)
    }

    func testAWordOnlyBeginsAtAWordBoundary() {
        let names = Expectation(["Meyer"])
        XCTAssertEqual(names.bonus(for: "Me", after: "Som"), 0)
        XCTAssertGreaterThan(names.bonus(for: " Me", after: "Frau"), 0)
        XCTAssertGreaterThan(names.bonus(for: " Me", after: ""), 0)
    }

    func testTermsOfSeveralWords() {
        XCTAssertGreaterThan(Expectation(["Hugging Face"]).bonus(for: " Face", after: "bei Hugging"), Expectation(["Face"]).bonus(for: " Face", after: "bei Hugging"))
    }

    func testAnUnlikelyBeginningIsOnlyUnlikelyAtTheBeginning() {
        let german = Expectation(["Ja"], notFirst: [" Ye"])
        XCTAssertLessThan(german.bonus(for: " Ye", after: ""), 0)
        XCTAssertEqual(german.bonus(for: " Ye", after: "Kanye"), 0)
        XCTAssertGreaterThan(german.bonus(for: " Ja", after: ""), 0)
    }

    func testWithoutWordsThereIsNoBonus() {
        XCTAssertTrue(Expectation([]).isEmpty)
        XCTAssertTrue(Expectation([""]).isEmpty)
        XCTAssertEqual(Expectation([]).bonus(for: " Me", after: ""), 0)
    }
}

final class LiveTranscriptTests: XCTestCase {
    private func text(_ versions: String...) -> LiveText {
        var transcript = LiveTranscript()
        versions.forEach { transcript.update($0) }
        return transcript.text
    }

    func testTheFirstVersionIsTentative() {
        XCTAssertEqual(text("Guten Morgen zusammen, wie geht es"), LiveText(tentative: "Guten Morgen zusammen, wie geht es"))
        XCTAssertTrue(text("").isEmpty)
    }

    func testWordsAreConfirmedOnceTwoVersionsAgree() {
        XCTAssertEqual(text("Wir treffen uns am", "Wir treffen uns am Montag um zehn"),
                       LiveText(confirmed: "Wir treffen uns am", tentative: "Montag um zehn"))
    }

    func testTheLastWordsStayTentative() {
        XCTAssertEqual(text("eins zwei drei vier", "eins zwei drei vier"), LiveText(confirmed: "eins", tentative: "zwei drei vier"))
    }

    func testADifferentWordStopsConfirming() {
        XCTAssertEqual(text("Das Meer war ruhig und schön", "Das mehr war ruhig und schön heute").confirmed, "Das")
    }

    /// Gesichertes ändert sich nie, auch wenn eine spätere Fassung es anders schreibt.
    func testConfirmedWordsNeverChange() {
        var transcript = LiveTranscript()
        var before = ""
        for version in ["eins zwei drei vier fünf", "eins zwei drei vier fünf sechs", "Eins, zwei drei vier fünf sechs sieben",
                        "eins zwei drei", "", "eins zwei drei vier fünf sechs sieben acht neun"] {
            transcript.update(version)
            XCTAssertTrue(transcript.text.confirmed.hasPrefix(before))
            before = transcript.text.confirmed
        }
    }

    /// Fasst eine spätere Fassung den Anfang viel kürzer zusammen, fehlt trotzdem nichts.
    func testItFindsItsPlaceFurtherAway() {
        var transcript = LiveTranscript()
        transcript.update("a b c d e f g h eins zwei drei vier fünf sechs")
        transcript.update("a b c d e f g h eins zwei drei vier fünf sechs")
        XCTAssertEqual(transcript.text.confirmed, "a b c d e f g h eins zwei drei")
        transcript.update("kurz eins zwei drei vier fünf sechs sieben")
        XCTAssertEqual(transcript.text.confirmed + " " + transcript.text.tentative, "a b c d e f g h eins zwei drei vier fünf sechs sieben")
    }

    /// „zwei tausend“ wird zu „2000“: Danach geht es an der richtigen Stelle weiter, ohne Wörter doppelt oder gar nicht.
    func testItFindsItsPlaceWhenTheBeginningIsWrittenDifferently() {
        var transcript = LiveTranscript()
        transcript.update("im Jahr zwei tausend war das Haus noch neu")
        transcript.update("im Jahr zwei tausend war das Haus noch neu und leer")
        XCTAssertEqual(transcript.text.confirmed, "im Jahr zwei tausend war das Haus noch")
        transcript.update("im Jahr 2000 war das Haus noch neu und leer aber")
        XCTAssertEqual(transcript.text, LiveText(confirmed: "im Jahr zwei tausend war das Haus noch neu", tentative: "und leer aber"))
    }
}
