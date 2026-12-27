import XCTest
@testable import Steno

/// Welche Puffer zur Aufnahme zählen – ohne Mikrofon, nur die Buchführung zwischen den Threads.
final class MicrophoneTests: XCTestCase {
    func testOnlyTheRunningDeviceCounts() {
        var capture = Microphone.Capture()
        let id = capture.request()
        XCTAssertNil(capture.receive([1], from: 1), "vor dem Start zählt nichts")
        XCTAssertTrue(capture.begin(id, session: 1))
        XCTAssertEqual(capture.receive([1, 2], from: 1), true, "der erste Puffer wird gemeldet")
        XCTAssertEqual(capture.receive([3], from: 1), false)
        XCTAssertNil(capture.receive([9], from: 2), "ein anderes Gerät zählt nicht")
        XCTAssertEqual(capture.samples, [1, 2, 3])
        XCTAssertTrue(capture.isLive(1))
        XCTAssertEqual(capture.end(), [1, 2, 3])
        XCTAssertFalse(capture.isLive(1))
        XCTAssertFalse(capture.isWanted(id))
    }

    func testLateBuffersAfterTheEndAreDropped() {
        var capture = Microphone.Capture()
        XCTAssertTrue(capture.begin(capture.request(), session: 1))
        _ = capture.receive([1], from: 1)
        _ = capture.end()
        XCTAssertNil(capture.receive([2], from: 1), "Puffer eines Geräts, das gerade anhält")
        XCTAssertTrue(capture.begin(capture.request(), session: 2))
        XCTAssertEqual(capture.receive([3], from: 2), true, "jede Aufnahme meldet ihren ersten Puffer")
        XCTAssertEqual(capture.end(), [3])
    }

    /// Kürzel wie ⌥L beenden die Aufnahme, bevor das Mikrofon läuft – dann darf es gar nicht erst angehen.
    func testRecordingEndedBeforeItsDeviceStarts() {
        var capture = Microphone.Capture()
        let first = capture.request()
        _ = capture.end()
        XCTAssertFalse(capture.begin(first, session: 1))
        let second = capture.request()
        XCTAssertFalse(capture.begin(first, session: 1), "eine ältere Aufnahme startet nicht mehr")
        XCTAssertTrue(capture.isWanted(second))
        XCTAssertTrue(capture.begin(second, session: 1))
    }

    /// Meetings starten ohne Nummer und sammeln nicht, sie bekommen die Abschnitte einzeln.
    func testMeetingsStartDirectlyAndDoNotCollect() {
        var capture = Microphone.Capture()
        capture.keeping = false
        XCTAssertTrue(capture.begin(nil, session: 1))
        XCTAssertEqual(capture.receive([1, 2], from: 1), true)
        XCTAssertEqual(capture.samples, [])
    }

    /// AirPods weg, das nächste Mikrofon übernimmt: Alles Gesagte bleibt in einer Aufnahme, der Startton kommt nur einmal.
    func testANewDeviceContinuesTheRecording() {
        var capture = Microphone.Capture()
        let id = capture.request()
        XCTAssertTrue(capture.begin(id, session: 1, at: 100))
        XCTAssertEqual(capture.receive([1, 2], from: 1, at: 101), true)
        XCTAssertTrue(capture.begin(id, session: 2, again: true, at: 104))
        XCTAssertFalse(capture.delivers)
        XCTAssertEqual(capture.quietSince, 101, "still ist es seit dem letzten Puffer, nicht seit dem Wechsel")
        XCTAssertNil(capture.receive([9], from: 1), "das alte Gerät zählt nicht mehr")
        XCTAssertEqual(capture.receive([3], from: 2, at: 105), false)
        XCTAssertEqual(capture.receive([4], from: 2, at: 106), false)
        XCTAssertEqual(capture.quietSince, 106)
        let pause = [Float](repeating: 0, count: 4_000)
        XCTAssertEqual(capture.end(), [1, 2] + pause + [3, 4])
    }

    func testANewDeviceDoesNotReviveAFinishedRecording() {
        var capture = Microphone.Capture()
        let id = capture.request()
        XCTAssertTrue(capture.begin(id, session: 1))
        _ = capture.end()
        XCTAssertFalse(capture.begin(id, session: 2, again: true))
    }

    /// Nur wenn wirklich Wörter fehlen können, gilt der Text als unvollständig.
    func testNoticesWhenAPieceIsMissing() {
        var capture = Microphone.Capture()
        let id = capture.request()
        XCTAssertTrue(capture.begin(id, session: 1, at: 100))
        XCTAssertFalse(capture.isIncomplete(at: 104), "vor dem ersten Ton fehlt nichts")
        _ = capture.receive([1], from: 1, at: 104)
        XCTAssertFalse(capture.isIncomplete(at: 104.5))
        XCTAssertTrue(capture.isIncomplete(at: 105.5), "gerade ausgefallen")
        XCTAssertTrue(capture.begin(id, session: 2, again: true, at: 104.3))
        _ = capture.receive([2], from: 2, at: 104.6)
        XCTAssertFalse(capture.isIncomplete(at: 104.7), "ein schneller Wechsel kostet kein Wort")
        _ = capture.receive([3], from: 2, at: 107)
        XCTAssertTrue(capture.isIncomplete(at: 107), "das Loch bleibt, auch wenn wieder Ton kommt")
        _ = capture.end()
        XCTAssertTrue(capture.begin(capture.request(), session: 3, at: 200))
        _ = capture.receive([4], from: 3, at: 201)
        XCTAssertFalse(capture.isIncomplete(at: 201))
    }

    func testReplacingADeviceThatNeverDeliveredStillReportsTheFirstBuffer() {
        var capture = Microphone.Capture()
        let id = capture.request()
        XCTAssertTrue(capture.begin(id, session: 1))
        XCTAssertTrue(capture.begin(id, session: 2, again: true))
        XCTAssertEqual(capture.receive([1], from: 2), true)
        XCTAssertEqual(capture.end(), [1], "ohne Ton davor auch keine Pause")
    }
}

/// Wann ein stummes Gerät neu geöffnet wird – und wann es genug ist.
final class MicrophoneRecoveryTests: XCTestCase {
    private func step(_ quiet: TimeInterval, _ running: TimeInterval?, _ allowance: TimeInterval) -> Microphone.Step {
        Microphone.nextStep(quiet: quiet, running: running, allowance: allowance)
    }

    func testALostDeviceIsReplacedAtOnce() {
        XCTAssertEqual(step(0.1, nil, 2), .reopen)
        XCTAssertEqual(step(6.9, nil, 5), .reopen, "kurz nach dem Abziehen gibt es manchmal noch kein neues")
        XCTAssertEqual(step(7, nil, 5), .giveUp)
    }

    func testARunningDeviceThatFallsSilentIsReplaced() {
        XCTAssertEqual(step(0.1, 60, 2), .wait)
        XCTAssertEqual(step(1.9, 60, 2), .wait)
        XCTAssertEqual(step(2, 60, 2), .reopen)
    }

    func testAFreshDeviceGetsTimeToStart() {
        XCTAssertEqual(step(4.9, 4.9, 5), .wait, "Bluetooth braucht manchmal Sekunden")
        XCTAssertEqual(step(5, 5, 5), .reopen)
        XCTAssertEqual(step(9, 2, 5), .wait, "auch wenn es davor schon lange still war")
        XCTAssertEqual(step(10, 5, 5), .giveUp)
    }
}

/// Welches Mikrofon geöffnet wird – ein Bluetooth-Headset nur, wenn es nicht anders geht.
final class MicrophoneChoiceTests: XCTestCase {
    func testBluetoothDefaultFallsBackToTheBuiltInMicrophone() {
        XCTAssertEqual(Microphone.choose(defaultIsBluetooth: true, lidClosed: false, builtInAvailable: true), .builtIn)
    }

    func testBluetoothStaysWhenTheBuiltInMicrophoneCannotHear() {
        XCTAssertEqual(Microphone.choose(defaultIsBluetooth: true, lidClosed: true, builtInAvailable: true), .systemDefault,
                       "zugeklappt ist das eingebaute stumm")
        XCTAssertEqual(Microphone.choose(defaultIsBluetooth: true, lidClosed: false, builtInAvailable: false), .systemDefault,
                       "etwa ein Mac mini ohne Mikrofon")
    }

    func testOtherMicrophonesFollowTheSystemSetting() {
        XCTAssertEqual(Microphone.choose(defaultIsBluetooth: false, lidClosed: false, builtInAvailable: true), .systemDefault)
        XCTAssertEqual(Microphone.choose(defaultIsBluetooth: false, lidClosed: true, builtInAvailable: true), .systemDefault)
    }
}
