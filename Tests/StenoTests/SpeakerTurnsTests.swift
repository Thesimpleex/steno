import XCTest
@testable import Steno

/// Wo ein Abschnitt geteilt wird und wem die Teile gehören.
final class SpeakerTurnsTests: XCTestCase {
    /// Stimmen je Zeitraum, in Bildern zu 10 ms; die übrige Zeit ist Stille.
    private func activity(_ count: Int, _ spans: (Range<Int>, voice: Int, level: Float)...) -> VoiceActivity {
        var values = [Float](repeating: 0.02, count: count * VoiceActivity.voices)
        for span in spans { for frame in span.0 { values[frame * VoiceActivity.voices + span.voice] = span.level } }
        return VoiceActivity(values: values)
    }

    private func voices(_ activity: VoiceActivity) -> [Int?] { SpeakerTurns.turns(in: activity).map(\.voice) }

    func testCutsInThePauseBetweenTwoVoices() {
        let turns = SpeakerTurns.turns(in: activity(1_000, (20..<480, 0, 0.95), (520..<980, 3, 0.95)))
        XCTAssertEqual(turns.map(\.voice), [0, 3])
        XCTAssertEqual(turns[0].frames.upperBound, 500, accuracy: 2)
        XCTAssertEqual(turns[0].frames.upperBound, turns[1].frames.lowerBound)
        XCTAssertEqual([turns[0].frames.lowerBound, turns[1].frames.upperBound], [0, 1_000], "kein Ton geht verloren")
    }

    func testAnInterjectionDoesNotSplitASentence() {
        XCTAssertEqual(voices(activity(800, (0..<800, 0, 0.9), (300..<330, 1, 0.9))), [0])
        XCTAssertEqual(voices(activity(800, (0..<300, 0, 0.9), (300..<330, 1, 0.9), (330..<800, 0, 0.9))), [0])
    }

    func testUncertainSpeechBelongsToNobody() {
        XCTAssertEqual(voices(activity(400, (0..<400, 2, 0.4))), [nil], "zu leise zu hören")
        XCTAssertEqual(voices(activity(400, (100..<120, 2, 0.9))), [nil], "zu kurz")
        XCTAssertEqual(voices(activity(400)), [nil])
        XCTAssertEqual(voices(activity(0)), [])
    }

    func testSplittingKeepsEverySample() {
        let chunk = Chunker.Chunk(offset: 7, samples: (0..<160_100).map(Float.init))
        let parts = SpeakerTurns.split(chunk, activity(1_000, (0..<500, 1, 0.9), (500..<1_000, 0, 0.9)))
        XCTAssertEqual(parts.map(\.voice), [1, 0])
        XCTAssertEqual(parts.flatMap(\.chunk.samples), chunk.samples)
        XCTAssertEqual(parts[1].chunk.offset, 7 + parts[0].chunk.duration, accuracy: 0.0001)
        XCTAssertEqual(SpeakerTurns.split(chunk, activity(0)).map(\.chunk), [chunk])
    }
}
