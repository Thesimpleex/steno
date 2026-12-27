import CryptoKit
import XCTest
@testable import Steno

/// Alles um das Sprechermodell herum, ohne das Modell selbst: Merkmale, Merker, Laden und Prüfen.
final class SpeakerModelTests: XCTestCase {
    // MARK: Merkmale

    func testFeaturesDoNotDependOnThePieces() {
        let sound = TestAudio.speech(1.3)
        let whole = MelFeatures().append(sound)
        let pieces = MelFeatures()
        var joined: [Float] = [], start = 0
        for size in [1, 100, 155, 7, 1_600, 4_000, sound.count] where start < sound.count {  // auch viel weniger als ein Fenster
            let end = min(start + size, sound.count)
            joined += pieces.append(Array(sound[start..<end]))
            start = end
        }
        XCTAssertEqual(joined, whole)
        XCTAssertEqual(whole.count / MelFeatures.bands, (sound.count - 256) / 160 + 1)
        XCTAssertEqual(MelFeatures().append([]), [])
    }

    func testAToneLandsInItsBand() {
        let tone = (0..<16_000).map { 0.3 * sin(2 * Float.pi * 1_000 * Float($0) / 16_000) }
        let features = MelFeatures().append(tone)
        let frame = Array(features[(50 * MelFeatures.bands)..<(51 * MelFeatures.bands)])
        // 1000 Hz ist auf Slaneys Skala 15; 8000 Hz sind gut 45, verteilt auf 129 Abstände.
        XCTAssertEqual(Double(frame.indices.max { frame[$0] < frame[$1] }!), 15 / 45.25 * 129 - 1, accuracy: 1.5)
    }

    /// Bild 12 eines Tons, nachgerechnet mit numpy nach denselben Formeln wie in NeMo (Fenster, FFT und Slaneys Tonhöhen).
    func testFeaturesMatchTheReference() {
        let sound = (0..<4_000).map { n -> Float in
            let t = Double(n) / 16_000
            return Float(0.3 * sin(2 * .pi * 440 * t) + 0.1 * sin(2 * .pi * 3_000 * t) + (n % 97 == 0 ? 0.2 : 0))
        }
        let frame = MelFeatures().append(sound)[(12 * MelFeatures.bands)...].prefix(MelFeatures.bands).map { $0 }
        for (band, value) in [(0, -13.060), (6, -10.654), (20, -2.995), (60, -9.308), (79, -5.922), (100, -5.668), (127, -4.884)] as [(Int, Float)] { XCTAssertEqual(frame[band], value, accuracy: 0.02, "Band \(band)") }
    }

    // MARK: Buchführung

    /// Ein Modell, das in jedem Bild die Nummer des Bilds meldet: Verschiebt sich etwas, fällt es sofort auf.
    private func counting(failing: Bool = false, _ steps: ((Int, Int) -> Void)? = nil) -> VoiceStream {
        var next = 0
        return VoiceStream { features, frames, core in
            XCTAssertEqual(features.count, frames * MelFeatures.bands)
            steps?(frames, core)
            defer { next += core }
            if failing { throw CocoaError(.featureUnsupported) }
            return (next..<(next + core)).flatMap { [Float](repeating: Float($0), count: VoiceActivity.voices) }
        }
    }

    func testAnswersBelongToTheRightMoment() {
        var steps: [(Int, Int)] = []
        let stream = counting { steps.append(($0, $1)) }
        let sound = TestAudio.silence(1)
        for _ in 0..<30 { stream.append(sound) }
        for (from, to) in [(2.0, 5.5), (5.5, 21.0), (24.0, 29.0)] {
            let activity = stream.voices(in: Int(from * 16_000)..<Int(to * 16_000))
            XCTAssertEqual(activity.count, Int(((to - from) * 100).rounded()))
            XCTAssertEqual(activity[0, 3], Float(from * 100))
            XCTAssertEqual(activity[activity.count - 1, 0], Float(to * 100) - 1)
        }
        XCTAssertTrue(steps.allSatisfy { $0.1 % 8 == 0 && $0.1 <= 1_024 && $0.0 - $0.1 <= 32 }, "nur ganze Schritte, nie zu viel auf einmal")
    }

    func testLongSilenceIsForgottenAndLaterAnswersStillFit() {
        let stream = counting()
        let sound = TestAudio.silence(10)
        for _ in 0..<12 { stream.append(sound) }
        XCTAssertEqual(stream.voices(in: 16_000..<32_000)[0, 0], 0, "zwei Minuten her: vergessen, aber kein Absturz")
        XCTAssertEqual(stream.voices(in: 110 * 16_000..<119 * 16_000)[0, 0], 11_000)
    }

    func testAFailedStepLeavesNobodySpeaking() {
        let stream = counting(failing: true)
        stream.append(TestAudio.silence(12))
        let activity = stream.voices(in: 0..<11 * 16_000)
        XCTAssertEqual(activity.count, 1_100)
        XCTAssertTrue(activity.values.allSatisfy { $0 == 0 })
        XCTAssertEqual(SpeakerTurns.turns(in: activity).map(\.voice), [nil])
    }

    // MARK: Merker

    func testMemoryKeepsTheClearestPlacesOfEveryVoice() {
        // 200 Schritte Stimme 0, 100 Schritte beide zugleich, 60 Schritte Stimme 1.
        let rows: [[Float]] = (0..<360).map { step in
            var row = [Float](repeating: 0.01, count: 8)
            if step < 300 { row[0] = 0.95 }
            if step >= 200 { row[1] = 0.95 }
            return row
        }
        let steps = (0..<360).flatMap { [Float](repeating: Float($0), count: 512) }
        let (kept, voices) = SpeakerModel.select(steps, rows.flatMap { $0 }, silence: [Float](repeating: -1, count: 512))
        XCTAssertEqual([kept.count / 512, voices.count / 8], [264, 264])
        let numbers = stride(from: 0, to: kept.count, by: 512).map { kept[$0] }
        XCTAssertEqual(numbers.filter { (200..<300).contains($0) }.count, 0, "wo beide zugleich reden, lernt man keine Stimme")
        XCTAssertGreaterThan(Set(numbers.filter { (0..<200).contains($0) }).count, 24)
        XCTAssertGreaterThan(Set(numbers.filter { $0 >= 300 }).count, 24)
        XCTAssertGreaterThanOrEqual(numbers.filter { $0 == -1 }.count, 8, "ein Platz Stille je Stimme")
    }

    // MARK: Laden

    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("steno-tests-\(UUID().uuidString)", isDirectory: true)
    private let suite = "steno-tests-\(UUID().uuidString)"
    private lazy var defaults = UserDefaults(suiteName: suite)!
    private let contents = ["modell/gewichte.bin": Data(repeating: 7, count: 5_000), "stille.bin": Data("still".utf8)]

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    private var target: URL { folder.appendingPathComponent("modell") }

    private var fetched = 0

    private func store(opens: Bool = true, serving served: [String: Data]? = nil, delay: Duration = .zero,
                       opening: @escaping () -> Void = {}) -> SpeakerModelStore {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let files = contents.sorted { $0.key < $1.key }.map { path, data in
            SpeakerModelFiles.File(path: path, bytes: Int64(data.count),
                                   sha256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(), source: path)
        }
        let served = served ?? contents
        return SpeakerModelStore(folder: target, files: files, defaults: defaults, fetch: { [folder] url, _ in
            await MainActor.run { self.fetched += 1 }
            try await Task.sleep(for: delay)
            let path = String(url.path.components(separatedBy: SpeakerModelFiles.revision + "/")[1])
            let part = folder.appendingPathComponent(UUID().uuidString)
            try served[path]!.write(to: part)
            return part
        }, open: { _ in
            opening()
            if !opens { throw CocoaError(.fileReadCorruptFile) }
            return Silent()
        })
    }

    private var onDisk: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    @MainActor func testLoadsOnlyWhenAskedAndStaysOff() async throws {
        let store = store()
        store.load()
        XCTAssertEqual(store.state, .missing, "ohne Wunsch kein Download")
        XCTAssertNil(store.makeTracker())

        store.turn(on: true)
        await settle(store)
        XCTAssertEqual(store.state, .ready)
        XCTAssertNotNil(store.makeTracker())
        XCTAssertEqual(try Data(contentsOf: target.appendingPathComponent("modell/gewichte.bin")), contents["modell/gewichte.bin"])
        XCTAssertEqual(onDisk, ["modell"], "nichts Halbes bleibt liegen")
        XCTAssertEqual(self.store().state, .ready, "auch nach einem Neustart")

        store.turn(on: false)
        XCTAssertEqual(store.state, .ready)
        XCTAssertNil(store.makeTracker())
        store.delete()
        XCTAssertEqual(store.state, .missing)
        XCTAssertEqual(onDisk, [])
    }

    @MainActor func testRefusesWhatDoesNotMatch() async {
        var wrong = contents
        wrong["modell/gewichte.bin"] = Data(repeating: 8, count: 5_000)  // gleich lang, anderer Inhalt
        let damaged = store(serving: wrong)
        damaged.turn(on: true)
        await settle(damaged)
        XCTAssertEqual(damaged.state, .failed(L("Die Prüfsumme stimmt nicht – bitte Steno aktualisieren.")))
        XCTAssertEqual(onDisk, [])
        XCTAssertNil(damaged.makeTracker())

        let unusable = store(opens: false)
        unusable.load()
        await settle(unusable)
        let message = L("Das Modell lässt sich auf diesem Mac nicht öffnen.")
        XCTAssertEqual(unusable.state, .failed(message))
        XCTAssertEqual(onDisk, [])

        fetched = 0
        let restarted = store()
        XCTAssertEqual(restarted.state, .failed(message))
        unusable.resume()
        restarted.resume()
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(fetched, 0, "nicht von selbst noch einmal 200 MB")
        restarted.load()
        await settle(restarted)
        XCTAssertEqual(restarted.state, .ready, "auf Wunsch schon")
        XCTAssertEqual(store().state, .ready)
    }

    @MainActor func testTurningOffWhileOpeningLeavesSomethingToDelete() async {
        let opening = DispatchSemaphore(value: 0), waiting = expectation(description: "öffnet")
        let store = store(opening: {
            waiting.fulfill()
            opening.wait()
        })
        store.turn(on: true)
        await fulfillment(of: [waiting], timeout: 5)
        store.turn(on: false)
        opening.signal()
        await settle(store)
        XCTAssertEqual(store.state, .ready, "das Modell liegt da und lässt sich löschen")
        XCTAssertNil(store.makeTracker())
        store.delete()
        XCTAssertEqual(onDisk, [])
    }

    /// Aus und gleich wieder an, während sich das Modell noch öffnet – und dann scheitert das Öffnen.
    @MainActor func testTurningOnAgainWaitsForTheFirstAttempt() async {
        let opening = DispatchSemaphore(value: 0), waiting = expectation(description: "öffnet")
        waiting.assertForOverFulfill = false
        let store = store(opens: false, opening: {
            waiting.fulfill()
            opening.wait()
        })
        store.turn(on: true)
        await fulfillment(of: [waiting], timeout: 5)
        store.turn(on: false)
        store.turn(on: true)
        XCTAssertNotEqual(store.state, .ready)
        opening.signal()
        opening.signal()
        await settle(store)
        XCTAssertEqual(store.state, .failed(L("Das Modell lässt sich auf diesem Mac nicht öffnen.")))
        XCTAssertEqual(onDisk, [])
    }

    @MainActor func testTurningOffStopsTheDownload() async {
        let store = store(delay: .milliseconds(200))
        store.turn(on: true)
        XCTAssertEqual(store.state, .loading(received: 0))
        store.turn(on: false)
        XCTAssertEqual(store.state, .missing)
        store.turn(on: true)  // gleich wieder an, während der erste Versuch noch aufräumt
        await settle(store)
        XCTAssertEqual(store.state, .ready)
        XCTAssertEqual(onDisk, ["modell"])
    }

    @MainActor private func settle(_ store: SpeakerModelStore) async {
        for _ in 0..<300 {
            switch store.state {
            case .ready, .failed: return
            default: try? await Task.sleep(for: .milliseconds(10))
            }
        }
    }

    private final class Silent: VoiceTracking {
        func append(_ samples: [Float]) {}
        func voices(in samples: Range<Int>) -> VoiceActivity { VoiceActivity(values: []) }
    }
}
