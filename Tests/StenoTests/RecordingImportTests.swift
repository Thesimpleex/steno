import AVFoundation
import XCTest
@testable import Steno

/// Aufnahme-Dateien zu Protokollen: mit selbst erzeugten Tondateien, einer Umwandlung ohne Whisper und einer Ablage im
/// Speicher.
final class RecordingImportTests: XCTestCase {
    private var folder: URL!
    private var recordings: RecordingImport!
    private var written: [MeetingFile] = []
    private var folderFails = false
    /// Sekunden Ton je Abschnitt, der bei Whisper ankam.
    private var heard: [TimeInterval] = []
    private let lock = NSLock()

    override func setUp() {
        continueAfterFailure = false
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("steno-tests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var filing = MeetingSession.Filing()
        filing.checkFolder = { [unowned self] in if self.folderFails { throw MeetingError.folderUnavailable("Meetings") } }
        filing.makeFolder = { [unowned self] in self.folder.appendingPathComponent($0.title) }
        filing.write = { [unowned self] file, _ in self.lock.withLock { self.written.append(file) } }
        recordings = RecordingImport(filing: filing)
        recordings.modelInterval = 0.02
        recordings.transcription = { [unowned self] samples, done in
            let number = self.lock.withLock {
                self.heard.append(Double(samples.count) / Chunker.sampleRate)
                return self.heard.count
            }
            done("Beitrag \(number)")
        }
    }

    override func tearDown() {
        recordings.cancel()
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: Lesen

    func testReadsAnyRateAndChannelCountAsWhisperNeedsIt() async throws {
        let file = try makeFile("Stereo.m4a", seconds: 3, rate: 44_100, channels: 2)
        let reader = try await RecordingReader(file)
        XCTAssertEqual(reader.duration, 3, accuracy: 0.1)
        var samples: [Float] = []
        while let next = try reader.next() { samples += next }
        XCTAssertEqual(Double(samples.count) / 16_000, 3, accuracy: 0.15)
        XCTAssertTrue((0.15...0.45).contains(samples.map(abs).max()!), "beide Kanäle zusammen")
    }

    func testTellsWhatIsWrongWithAFile() async throws {
        let text = folder.appendingPathComponent("Notiz.m4a")
        try Data("kein Ton".utf8).write(to: text)
        await expect(.unreadable, for: text)
        await expect(.unreadable, for: folder.appendingPathComponent("gibt es nicht.mp3"))
    }

    // MARK: Protokoll

    func testARecordingBecomesATranscriptWithTimestamps() throws {
        // Zwei Beiträge mit gut vier Sekunden Pause dazwischen.
        let file = try makeFile("Gespräch mit Anna.wav", samples: TestAudio.speech(5) + TestAudio.silence(4) + TestAudio.speech(3))
        let recorded = Date(timeIntervalSince1970: 1_780_000_000)
        try FileManager.default.setAttributes([.creationDate: recorded, .modificationDate: recorded.addingTimeInterval(60)],
                                              ofItemAtPath: file.path)
        run([file])
        let result = try XCTUnwrap(written.first)
        XCTAssertEqual(result.info.title, "Gespräch mit Anna")
        XCTAssertEqual(result.info.othersLabel, L("Aufnahme"))
        XCTAssertEqual(result.info.startedAt, recorded, "wann aufgenommen wurde, nicht wann umgewandelt")
        XCTAssertEqual(result.info.duration, 12, accuracy: 0.1)
        XCTAssertEqual(result.entries.map(\.kind), [.speech(.others, "Beitrag 1"), .speech(.others, "Beitrag 2")])
        XCTAssertEqual(result.entries[0].offset, 0, accuracy: 0.6)
        XCTAssertEqual(result.entries[1].offset, 9, accuracy: 0.6)
        XCTAssertNil(recordings.progress)
        XCTAssertEqual(recordings.outcomes.map(\.incomplete), [false])
        guard case .success(let item)? = recordings.outcomes.first?.result else { return XCTFail("fertig") }
        XCTAssertEqual(item.info, result.info)
    }

    func testTheOriginalStaysAsItWas() throws {
        let file = try makeFile("Memo.wav", samples: TestAudio.speech(3))
        let before = try Data(contentsOf: file)
        run([file])
        XCTAssertEqual(try Data(contentsOf: file), before)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["Memo.wav"], "keine Kopie des Tons")
    }

    func testSilenceLeavesNoTranscript() throws {
        run([try makeFile("Stille.wav", samples: TestAudio.silence(4))])
        XCTAssertTrue(written.isEmpty)
        XCTAssertEqual(failure(0) as? RecordingError, .noSpeech)
    }

    /// Ein abgebrochener Download: Was sich lesen ließ, bleibt – mit einem Hinweis, wo es aufhört.
    func testADamagedEndKeepsWhatCameBefore() throws {
        let whole = try makeFile("Ganz.m4a", samples: TestAudio.speech(60))
        let faststart = folder.appendingPathComponent("Vorn.m4a")
        // Das Verzeichnis muss vorn liegen, sonst fehlt es der halben Datei ganz.
        let export = try XCTUnwrap(AVAssetExportSession(asset: AVURLAsset(url: whole), presetName: AVAssetExportPresetPassthrough))
        export.outputURL = faststart
        export.outputFileType = .m4a
        export.shouldOptimizeForNetworkUse = true
        let exported = expectation(description: "umgeschrieben")
        export.exportAsynchronously { exported.fulfill() }
        wait(for: [exported], timeout: 10)
        let data = try Data(contentsOf: faststart)
        let half = folder.appendingPathComponent("Halb.m4a")
        try data.prefix(data.count / 2).write(to: half)

        run([half])
        let entries = try XCTUnwrap(written.first?.entries)
        XCTAssertGreaterThan(entries.count, 1)
        guard case .note = entries.last?.kind else { return XCTFail("der Hinweis steht am Ende") }
        XCTAssertGreaterThan(entries.last!.offset, 5)
        XCTAssertLessThan(entries.last!.offset, 59)
        XCTAssertEqual(recordings.outcomes.map(\.incomplete), [true])
    }

    /// Eine kaputte Datei hält die anderen nicht auf.
    func testSeveralFilesOneAfterAnother() throws {
        let first = try makeFile("Eins.wav", samples: TestAudio.speech(3))
        let broken = folder.appendingPathComponent("Kaputt.mp3")
        try Data("kein Ton".utf8).write(to: broken)
        let last = try makeFile("Zwei.wav", samples: TestAudio.speech(3))
        run([first, broken, last, first])
        XCTAssertEqual(written.map(\.info.title), ["Eins", "Zwei"], "doppelt abgelegt heißt einmal umgewandelt")
        XCTAssertEqual(recordings.outcomes.map(\.name), ["Eins", "Kaputt", "Zwei"])
        XCTAssertEqual(failure(1) as? RecordingError, .unreadable)
    }

    func testAnUnusableFolderIsReportedBeforeTheWork() throws {
        folderFails = true
        run([try makeFile("Memo.wav", samples: TestAudio.speech(3))])
        XCTAssertTrue(heard.isEmpty)
        XCTAssertNotNil(failure(0) as? MeetingError)
    }

    // MARK: Modell und Abbrechen

    func testWaitsForAModel() throws {
        let transcription = recordings.transcription
        recordings.transcription = nil
        recordings.add([try makeFile("Memo.wav", samples: TestAudio.speech(3))])
        wait { self.recordings.progress?.waitsForModel == true }
        recordings.transcription = transcription
        wait { self.recordings.progress == nil }
        XCTAssertEqual(written.count, 1)
    }

    /// Wird das Modell gewechselt, bevor ein Abschnitt dran war, kommt er beim nächsten noch einmal.
    func testAModelChangeLosesNothing() throws {
        let transcription = recordings.transcription
        recordings.transcription = { [unowned self] _, done in
            done(nil)
            DispatchQueue.main.async { self.recordings.transcription = transcription }
        }
        run([try makeFile("Memo.wav", samples: TestAudio.speech(3))])
        XCTAssertEqual(written.first?.entries.map(\.kind), [.speech(.others, "Beitrag 1")])
    }

    func testCancelingLeavesNothingAndAllowsANewStart() throws {
        let transcription = recordings.transcription
        var pending: ((String?) -> Void)?
        recordings.transcription = { _, done in DispatchQueue.main.async { pending = done } }
        let file = try makeFile("Memo.wav", samples: TestAudio.speech(3))
        recordings.add([file, try makeFile("Danach.wav", samples: TestAudio.speech(3))])
        wait { pending != nil }
        XCTAssertEqual(recordings.progress?.remaining, 1)
        recordings.cancel()
        XCTAssertNil(recordings.progress)
        recordings.transcription = transcription
        recordings.add([file])
        pending?("zu spät")
        wait { self.recordings.progress == nil && !self.recordings.outcomes.isEmpty }
        XCTAssertEqual(written.map(\.info.title), ["Memo"])
        XCTAssertEqual(written.first?.entries.map(\.kind), [.speech(.others, "Beitrag 1")])
    }

    /// Eine Datei herausnehmen, wartend oder in Arbeit, hält die anderen nicht auf und verwirft keine Ergebnisse.
    func testCancelingOneFileKeepsTheOthers() throws {
        let transcription = recordings.transcription
        let files = try ["Eins", "Zwei", "Drei", "Vier"].map { try makeFile("\($0).wav", samples: TestAudio.speech(3)) }
        var pending: ((String?) -> Void)?
        recordings.transcription = { [unowned self] samples, done in
            if self.recordings.current == files[1] { DispatchQueue.main.async { pending = done } } else { transcription?(samples, done) }
        }
        recordings.add(files)
        wait { pending != nil }
        XCTAssertEqual(recordings.waiting, Array(files[2...]))
        recordings.cancel(files[2])
        XCTAssertEqual(recordings.progress?.remaining, 1)
        recordings.cancel(files[1])
        pending?("zu spät")
        wait { self.recordings.progress == nil }
        XCTAssertEqual(written.map(\.info.title), ["Eins", "Vier"])
        XCTAssertEqual(recordings.outcomes.map(\.name), ["Eins", "Vier"])
        XCTAssertNil(recordings.current)
    }

    func testCancelingTheOnlyFileEndsTheWork() throws {
        recordings.transcription = nil
        let file = try makeFile("Memo.wav", samples: TestAudio.speech(3))
        recordings.add([file])
        wait { self.recordings.progress?.waitsForModel == true }
        recordings.cancel(file)
        XCTAssertNil(recordings.progress)
        recordings.transcription = { _, done in done("zu spät") }
        RunLoop.main.run(until: .now + 0.2)
        XCTAssertTrue(recordings.outcomes.isEmpty)
        XCTAssertTrue(written.isEmpty)
    }

    /// Abgebrochen, während das Protokoll schon geschrieben wird: Es bleibt keins liegen.
    func testCancelingWhileFilingLeavesNoTranscript() throws {
        let target = folder.appendingPathComponent("Ablage")
        let writing = expectation(description: "schreibt"), release = DispatchSemaphore(value: 0)
        var filing = MeetingSession.Filing()
        filing.checkFolder = {}
        filing.makeFolder = { _ in
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            return target
        }
        filing.write = { _, _ in
            writing.fulfill()
            release.wait()
        }
        recordings = RecordingImport(filing: filing)
        recordings.transcription = { _, done in done("Beitrag") }
        recordings.add([try makeFile("Memo.wav", samples: TestAudio.speech(3))])
        wait(for: [writing], timeout: 10)
        recordings.cancel()
        release.signal()
        wait { !FileManager.default.fileExists(atPath: target.path) }
        XCTAssertTrue(recordings.outcomes.isEmpty)
    }

    // MARK: Ergebnisse

    func testATrashedTranscriptIsNoLongerOffered() throws {
        let item = MeetingLibrary.Item(folder: folder.appendingPathComponent("Memo"), info: MeetingInfo(title: "Memo", startedAt: .now, sources: []))
        let outcome = RecordingImport.Outcome(name: "Memo", result: .success(item))
        XCTAssertNil(outcome.transcript)
        XCTAssertNil(outcome.failure)
        try FileManager.default.createDirectory(at: item.folder, withIntermediateDirectories: true)
        XCTAssertEqual(outcome.transcript, item)
    }

    func testEveryFailureIsExplained() {
        for error in [RecordingError.unreadable, .noSound, .noSpeech] as [Error] + [MeetingError.folderUnavailable("Meetings")] {
            let outcome = RecordingImport.Outcome(name: "Memo", result: .failure(error))
            XCTAssertTrue(outcome.failure?.hasPrefix(error.localizedDescription) == true, "\(error)")
            XCTAssertEqual(outcome.failure == error.localizedDescription, error as? RecordingError != .unreadable, "nur hier hilft ein Hinweis")
            XCTAssertNil(outcome.transcript)
        }
    }

    // MARK: Hilfen

    /// Wandelt um und wartet, bis alles fertig ist.
    private func run(_ files: [URL]) {
        recordings.add(files)
        wait { self.recordings.progress == nil && !self.recordings.outcomes.isEmpty }
    }

    private func wait(_ condition: @escaping () -> Bool, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date.now.addingTimeInterval(10)
        while !condition(), Date.now < deadline { RunLoop.main.run(until: .now + 0.01) }
        XCTAssertTrue(condition(), "dauert zu lange", file: file, line: line)
    }

    private func failure(_ index: Int) -> Error? {
        guard recordings.outcomes.indices.contains(index), case .failure(let error) = recordings.outcomes[index].result else { return nil }
        return error
    }

    private func expect(_ expected: RecordingError, for file: URL) async {
        do {
            _ = try await RecordingReader(file)
            XCTFail("müsste scheitern")
        } catch {
            XCTAssertEqual(error as? RecordingError, expected)
        }
    }

    private func makeFile(_ name: String, samples: [Float]) throws -> URL {
        try makeFile(name, rate: 16_000, channels: 1, frames: samples.count) { samples[$0] }
    }

    private func makeFile(_ name: String, seconds: Double, rate: Double, channels: AVAudioChannelCount) throws -> URL {
        try makeFile(name, rate: rate, channels: channels, frames: Int(seconds * rate)) {
            0.2 * Float(sin(2 * .pi * 220 * Double($0) / rate))
        }
    }

    private func makeFile(_ name: String, rate: Double, channels: AVAudioChannelCount, frames: Int,
                          _ value: (Int) -> Float) throws -> URL {
        let url = folder.appendingPathComponent(name)
        let compressed = url.pathExtension == "m4a"
        let settings: [String: Any] = [AVFormatIDKey: compressed ? kAudioFormatMPEG4AAC : kAudioFormatLinearPCM,
                                       AVSampleRateKey: rate, AVNumberOfChannelsKey: channels]
        let file = try AVAudioFile(forWriting: url, settings: settings)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(frames))!
        buffer.frameLength = buffer.frameCapacity
        for channel in 0..<Int(channels) {
            for i in 0..<frames { buffer.floatChannelData![channel][i] = value(i) }
        }
        try file.write(from: buffer)
        return url
    }
}
