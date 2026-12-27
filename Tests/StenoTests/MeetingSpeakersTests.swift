import AppKit
import AVFoundation
import XCTest
@testable import Steno

/// Vom Ton bis zur Person im Protokoll, im laufenden Meeting und bei Aufnahmen – mit einem Hörer, der nach Fahrplan
/// Stimmen meldet, statt sie zu erkennen.
final class MeetingSpeakersTests: XCTestCase {
    private let you = Source(), others = Source()
    private var tracker: ScriptedVoices?
    private var session: MeetingSession!
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("steno-tests-\(UUID().uuidString)", isDirectory: true)
    private let lock = NSLock()
    private var written: [MeetingFile] = []

    private var filing: MeetingSession.Filing {
        MeetingSession.Filing(checkFolder: {}, makeFolder: { [folder] _ in folder },
                              write: { [unowned self] file, _ in lock.withLock { written.append(file) } }, saveImage: { _, _, _ in "" })
    }

    override func tearDown() {
        session?.stop()
        wait { self.session?.state ?? .idle == .idle }
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: Meeting

    func testEveryVoiceGetsItsOwnName() {
        start(ScriptedVoices([(0, 10, 0), (10, 20, 1)]))
        others.play(TestAudio.speech(6) + TestAudio.silence(3) + TestAudio.speech(6) + TestAudio.silence(3))
        wait { self.session.entries.count == 3 }
        XCTAssertEqual(session.entries.map(\.person), [1, 1, 2], "der zweite Abschnitt ist dort geteilt, wo jemand anderes weiterspricht")
        XCTAssertEqual(session.info.people?.map(\.id), [1, 2])
        XCTAssertEqual(session.entries[2].offset, 10, accuracy: 0.6)
    }

    func testYourMicrophoneIsNeverSplit() {
        start(ScriptedVoices([(0, 60, 4)]))
        you.play(TestAudio.speech(6) + TestAudio.silence(3))
        wait { !self.session.entries.isEmpty }
        XCTAssertEqual(session.entries.map(\.person), [nil])
        XCTAssertEqual(session.info.people, [])
        XCTAssertEqual(tracker?.heard, 0)
    }

    func testWithoutAModelNothingChanges() {
        start(nil)
        others.play(TestAudio.speech(6) + TestAudio.silence(3))
        wait { !self.session.entries.isEmpty }
        XCTAssertEqual(session.entries.map(\.person), [nil])
        XCTAssertNil(session.info.people)
    }

    /// Im Ruhezustand kommt kein Ton. Auf der Uhr des Meetings klafft dann eine Lücke, im gehörten Ton nicht.
    func testVoicesStayInStepAfterSleep() {
        start(ScriptedVoices([(0, 5, 0), (5, 10, 1)]))
        others.play(TestAudio.speech(5))
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: nil)
        wait { self.session.entries.count == 1 }
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
        others.play(TestAudio.speech(5) + TestAudio.silence(3))
        wait { self.session.entries.count == 2 }
        XCTAssertEqual(session.entries.map(\.person).sorted { ($0 ?? 0) < ($1 ?? 0) }, [1, 2], "ganze Abschnitte, keiner zerteilt")
    }

    func testStoppingKeepsTheLastSentenceAndForgetsTheVoices() {
        start(ScriptedVoices([(0, 60, 0)]))
        let remembered = Weak(tracker)
        XCTAssertNotNil(remembered.value)
        others.play(TestAudio.speech(5))
        session.stop()
        tracker = nil
        wait { self.session.state == .idle }
        XCTAssertEqual(session.entries.map(\.person), [1])
        XCTAssertNil(remembered.value, "mit dem Meeting endet alles, was über die Stimmen bekannt war")
    }

    func testMergedVoicesStayMerged() {
        start(ScriptedVoices([(0, 9, 0), (9, 18, 1), (18, 60, 1)]))
        let part = TestAudio.speech(6) + TestAudio.silence(3)
        others.play(part + part)
        wait { self.session.entries.count == 2 }
        session.editPeople(.merge(2, into: 1))
        others.play(part)
        wait { self.session.entries.count == 3 }
        XCTAssertEqual(session.entries.map(\.person), [1, 1, 1])
        session.undoPeople?()
        XCTAssertEqual(session.entries.map(\.person), [1, 2, 2], "zurück, auch für das, was inzwischen gesagt wurde")
        XCTAssertNil(session.undoPeople)
    }

    /// Einen Satz umzuhängen, heißt nicht, dass die Stimme jemand anderem gehört.
    func testReassigningASentenceDoesNotMoveTheVoice() {
        start(ScriptedVoices([(0, 9, 0), (9, 18, 1), (18, 60, 0)]))
        let part = TestAudio.speech(6) + TestAudio.silence(3)
        others.play(part + part)
        wait { self.session.entries.count == 2 }
        session.editPeople(.assign([session.entries[0].id], to: 2))
        others.play(part)
        wait { self.session.entries.count == 3 }
        XCTAssertEqual(session.entries.map(\.person), [2, 2, 3])
    }

    func testRemovingTheOnlySentenceRemovesThePerson() {
        start(ScriptedVoices([(0, 9, 0), (9, 18, 1)]))
        let part = TestAudio.speech(6) + TestAudio.silence(3)
        others.play(part + part)
        wait { self.session.entries.count == 2 }
        session.remove(session.entries[1])
        XCTAssertEqual(session.info.people?.map(\.id), [1])
    }

    /// Ohne Kopfhörer hört das Mikrofon beide Anderen in einem Stück; im Ton des Macs sind sie nach Stimmen geteilt.
    func testEchoOfTwoVoicesIsDropped() {
        let first = "Das Design ist seit gestern freigegeben.", second = "Dann fangen wir am Montag mit den Texten an."
        var entries: [MeetingEntry] = []
        entries.addSpeech(first, by: .others, person: 1, at: 60)
        entries.addSpeech(first + " " + second, by: .you, at: 61)
        XCTAssertEqual(entries.count, 2, "die zweite Hälfte fehlt noch")
        entries.addSpeech(second, by: .others, person: 2, at: 64)
        XCTAssertEqual(entries.map(\.person), [1, 2])
        entries.addSpeech(first + " " + second, by: .you, at: 61)
        XCTAssertEqual(entries.count, 2)
        entries.addSpeech("Den Montag würde ich gern noch einmal verschieben.", by: .you, at: 66)
        XCTAssertEqual(entries.count, 3)
    }

    // MARK: Aufnahmen

    func testARecordingNamesItsSpeakers() throws {
        let info = try convert(ScriptedVoices([(0, 9, 2), (9, 30, 0)])).info
        XCTAssertEqual(info.people?.map(\.id), [1, 2])
        XCTAssertEqual(info.othersLabel, L("Andere"))
    }

    func testARecordingWithOneVoiceStaysARecording() throws {
        let file = try convert(ScriptedVoices([(0, 30, 0)]))
        XCTAssertEqual(file.entries.map(\.person), [1, 1])
        XCTAssertEqual(Set(file.entries.map(file.info.speakerName(of:))), [L("Aufnahme")])
    }

    func testARecordingWithoutAModelIsAsBefore() throws {
        let file = try convert(nil)
        XCTAssertNil(file.info.people)
        XCTAssertEqual(file.entries.map(\.person), [nil, nil])
    }

    // MARK: Hilfen

    private func start(_ voices: ScriptedVoices?) {
        tracker = voices
        session = MeetingSession(microphone: you, systemAudio: others, filing: filing, makeTracker: { [weak voices] in voices })
        session.transcription = { _, done in done("Ein Beitrag") }
        var answered = false
        session.start(title: "", sources: [.microphone, .systemAudio]) { _ in answered = true }
        wait { answered && (voices == nil || self.session.info.people != nil) }
        XCTAssertEqual(session.state, .running)
    }

    /// Zwei Beiträge von sechs Sekunden mit drei Sekunden Pause dahinter.
    private func convert(_ voices: ScriptedVoices?) throws -> MeetingFile {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let part = TestAudio.speech(6) + TestAudio.silence(3), samples = part + part
        let url = folder.appendingPathComponent("Runde.wav")
        do {
            let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1])
            let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(samples.count))!
            buffer.frameLength = buffer.frameCapacity
            for index in samples.indices { buffer.floatChannelData![0][index] = samples[index] }
            try file.write(from: buffer)
        }
        let recordings = RecordingImport(filing: filing)
        recordings.makeTracker = { voices }
        recordings.transcription = { _, done in done("Ein Beitrag") }
        recordings.add([url])
        wait(seconds: 5) { !recordings.outcomes.isEmpty }
        return try XCTUnwrap(lock.withLock { written.last })
    }

    private func wait(seconds: TimeInterval = 5, line: UInt = #line, _ condition: () -> Bool) {
        let deadline = Date.now.addingTimeInterval(seconds)
        while !condition(), Date.now < deadline { RunLoop.main.run(until: .now + 0.01) }
        XCTAssertTrue(condition(), "nicht rechtzeitig", line: line)
    }
}

private struct Weak {
    weak var value: ScriptedVoices?
    init(_ value: ScriptedVoices?) { self.value = value }
}

private final class Source: AudioSource {
    var onSamples: (([Float]) -> Void)?
    var onLevel: ((Float) -> Void)?
    var lacksPermission: Bool { false }
    func start() throws {}
    func stopCapture() {}
    func play(_ samples: [Float]) { onSamples?(samples) }
}

/// Meldet Stimmen nach Fahrplan: von … bis (Sekunden im gehörten Ton), Stimme.
private final class ScriptedVoices: VoiceTracking {
    private let script: [(from: Double, to: Double, voice: Int)]
    private let lock = NSLock()
    private var count = 0
    var heard: Int { lock.withLock { count } }

    init(_ script: [(from: Double, to: Double, voice: Int)]) { self.script = script }

    func append(_ samples: [Float]) { lock.withLock { count += samples.count } }

    func voices(in samples: Range<Int>) -> VoiceActivity {
        XCTAssertLessThanOrEqual(samples.upperBound, heard, "erst hören, dann fragen")
        var values = [Float](repeating: 0, count: samples.count / VoiceActivity.samplesPerFrame * VoiceActivity.voices)
        for frame in 0..<values.count / VoiceActivity.voices {
            let time = Double(samples.lowerBound + frame * VoiceActivity.samplesPerFrame) / Chunker.sampleRate
            for span in script where span.from <= time && time < span.to { values[frame * VoiceActivity.voices + span.voice] = 0.95 }
        }
        return VoiceActivity(values: values)
    }
}
