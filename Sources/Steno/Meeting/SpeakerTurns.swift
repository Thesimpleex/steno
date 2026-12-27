import Foundation

/// Teilt einen Abschnitt dort, wo jemand anderes weiterspricht, und sagt zu jedem Teil, welche Stimme es war.
enum SpeakerTurns {
    struct Turn: Equatable {
        /// In Bildern zu 10 ms seit Beginn des Abschnitts.
        var frames: Range<Int>
        /// nil: Das war nicht sicher zu hören. Lieber „Andere“ als der falsche Name.
        var voice: Int?
    }

    /// So viel muss für einen Wechsel sprechen, gemessen in Bildern, in denen allein die andere Stimme zu hören ist. Ein „Mhm“
    /// oder „Ja, genau“ mitten im Satz teilt ihn nicht – Whisper versteht ganze Sätze besser als Schnipsel.
    private static let patience: Float = 50
    /// Ab hier gilt eine Stimme als zu hören.
    private static let audible: Float = 0.5
    /// Kürzer war niemand sicher zu erkennen, 0,3 s.
    private static let leastFrames = 30
    /// So viel vom Gesagten muss zur Stimme passen.
    private static let leastShare: Float = 0.7

    static func turns(in activity: VoiceActivity) -> [Turn] {
        let count = activity.count
        guard count > 0 else { return [] }
        let path = bestPath(activity)
        var turns: [Turn] = []
        var start = 0
        for frame in 1...count where frame == count || path[frame] != path[start] {
            turns.append(Turn(frames: start..<frame, voice: path[start]))
            start = frame
        }
        for index in turns.indices.dropLast() {
            let cut = pause(around: turns[index].frames.upperBound, activity, in: turns[index].frames.lowerBound..<turns[index + 1].frames.upperBound)
            turns[index].frames = turns[index].frames.lowerBound..<cut
            turns[index + 1].frames = cut..<turns[index + 1].frames.upperBound
        }
        return turns.map { Turn(frames: $0.frames, voice: certain($0, activity) ? $0.voice : nil) }
    }

    /// Der Weg durch die Stimmen, der am besten zum Gehörten passt, wenn jeder Wechsel etwas kostet (Viterbi).
    private static func bestPath(_ activity: VoiceActivity) -> [Int] {
        let voices = VoiceActivity.voices
        var cost = [Float](repeating: 0, count: voices)
        var origin = [Int8](repeating: 0, count: activity.count * voices)
        for frame in 0..<activity.count {
            let cheapest = cost.indices.min { cost[$0] < cost[$1] }!
            let loudest = (0..<voices).reduce(0) { max($0, activity[frame, $1]) }
            var next = cost
            for voice in 0..<voices {
                let switched = cost[cheapest] + patience < cost[voice]
                origin[frame * voices + voice] = Int8(switched ? cheapest : voice)
                // In Pausen kostet nichts etwas; sonst, was dieser Stimme zur deutlichsten fehlt.
                next[voice] = min(cost[cheapest] + patience, cost[voice]) + (loudest > audible ? loudest - activity[frame, voice] : 0)
            }
            cost = next
        }
        var path = [Int](repeating: 0, count: activity.count)
        var voice = cost.indices.min { cost[$0] < cost[$1] }!
        for frame in path.indices.reversed() {
            path[frame] = voice
            voice = Int(origin[frame * voices + voice])
        }
        return path
    }

    /// Geschnitten wird mitten in der nächsten Pause, wenn es im Umkreis einer halben Sekunde eine gibt.
    private static func pause(around cut: Int, _ activity: VoiceActivity, in range: Range<Int>) -> Int {
        func quiet(_ frame: Int) -> Bool { (0..<VoiceActivity.voices).allSatisfy { activity[frame, $0] < audible } }
        let near = max(range.lowerBound + 1, cut - 50)..<min(range.upperBound, cut + 50)
        guard let frame = near.filter(quiet).min(by: { abs($0 - cut) < abs($1 - cut) }) else { return cut }
        var (first, last) = (frame, frame)
        while first - 1 > range.lowerBound, quiet(first - 1) { first -= 1 }
        while last + 1 < range.upperBound, quiet(last + 1) { last += 1 }
        return (first + last) / 2
    }

    private static func certain(_ turn: Turn, _ activity: VoiceActivity) -> Bool {
        guard let voice = turn.voice else { return false }
        var spoken = 0, own = 0
        for frame in turn.frames where (0..<VoiceActivity.voices).contains(where: { activity[frame, $0] > audible }) {
            spoken += 1
            if activity[frame, voice] > audible { own += 1 }
        }
        return own >= leastFrames && Float(own) >= leastShare * Float(spoken)
    }
}

extension VoiceTracking {
    /// `start`: das erste Sample des Abschnitts, gezählt seit dem ersten `append`.
    func split(_ chunk: Chunker.Chunk, from start: Int) -> [(chunk: Chunker.Chunk, voice: Int?)] {
        SpeakerTurns.split(chunk, voices(in: start..<start + chunk.samples.count))
    }
}

extension SpeakerTurns {
    /// Ein Abschnitt, geteilt nach Stimmen, mit seinem Ton.
    static func split(_ chunk: Chunker.Chunk, _ activity: VoiceActivity) -> [(chunk: Chunker.Chunk, voice: Int?)] {
        let turns = turns(in: activity)
        guard turns.count > 1 else { return [(chunk, turns.first?.voice)] }
        return turns.enumerated().map { index, turn in
            let start = min(turn.frames.lowerBound * VoiceActivity.samplesPerFrame, chunk.samples.count)
            // Der letzte Teil nimmt mit, was kein ganzes Bild mehr ergab.
            let end = index == turns.count - 1 ? chunk.samples.count : min(turn.frames.upperBound * VoiceActivity.samplesPerFrame, chunk.samples.count)
            return (Chunker.Chunk(offset: chunk.offset + Double(start) / Chunker.sampleRate, samples: Array(chunk.samples[start..<end])), turn.voice)
        }
    }
}
