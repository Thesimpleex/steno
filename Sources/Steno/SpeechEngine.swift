import Accelerate
import Foundation

/// Ein geladenes Sprachmodell. Nicht threadsicher – der `Transcriber` ruft es immer auf derselben Queue auf.
protocol SpeechEngine: AnyObject {
    /// So viele Samples (16 kHz) liest das Modell auf einmal.
    var window: Int { get }
    /// Was ein Durchlauf kostet, egal wie kurz er ist, in Samples Ton. nil: Das Modell liest Längeres nicht am Stück.
    var passCost: Int? { get }

    /// Einmal ins Leere rechnen, damit beim ersten Diktat schon alles vorbereitet ist.
    func warmUp()
    /// Welche Sprache gesprochen wird. „auto“, wenn das Modell das beim Umwandeln selbst merkt.
    func detectLanguage(of samples: [Float]) -> String
    /// `words`: eigene Wörter aus dem Wörterbuch. `language`: Kürzel wie „de“ oder „auto“. nil: Das Modell konnte nicht
    /// rechnen oder wurde abgebrochen.
    func transcribe(_ samples: [Float], words: [String], language: String, cancellation: Cancellation?) -> String?
    /// Letzter Schliff am ganzen Text.
    func polish(_ text: String, language: String) -> String
    /// Gibt das Modell frei; danach kommt kein Aufruf mehr.
    func close()
}

/// Teilt lange Aufnahmen in Abschnitte, die in ein Fenster passen. Wo geschnitten wird, hängt nur vom Ton bis dahin ab:
/// So ergeben sich während der Aufnahme dieselben Abschnitte wie am Ende, und nach dem Loslassen fehlt nur noch der letzte.
enum Segments {
    /// Steht im Text, wo das Modell trotz Sprache nichts geliefert hat.
    static let gap = "…"
    static func isOnlyGaps(_ text: String) -> Bool { !text.isEmpty && text.components(separatedBy: " ").allSatisfy { $0 == gap } }

    static func split(_ samples: [Float], window: Int) -> [Range<Int>] {
        var segments: [Range<Int>] = []
        var start = 0
        while samples.count - start > window {
            let cut = pause(in: samples, from: start + window / 2, to: start + window)
            segments.append(start..<cut)
            start = cut
        }
        if start < samples.count { segments.append(start..<samples.count) }
        return segments
    }

    /// Fügt zwei Abschnitte zusammen. Jeder für sich endet mit einem Punkt und beginnt groß, auch mitten im Satz. `seam`
    /// ist der Text rund um den Schnitt: Kommen beide Wörter dort nebeneinander vor, gelten das Satzzeichen dazwischen und
    /// die Schreibung von dort. Ein Wort direkt am Schnitt, das dort fehlt, war nur ein Bruchstück und fällt weg.
    static func join(_ first: String, _ second: String, seam: String?) -> String {
        guard !first.isEmpty, !second.isEmpty else { return first + second }
        var left = first.components(separatedBy: " "), right = second.components(separatedBy: " ")
        let words = (seam ?? "").components(separatedBy: " "), keys = words.map(key)
        dropFragment(&left, &right, keys)
        let end = key(left.last!), begin = key(right[0])
        let places = keys.indices.dropLast().filter { !end.isEmpty && keys[$0] == end && keys[$0 + 1] == begin }
        // Stehen die beiden mehrmals da, zählt die Stelle, an der auch die Nachbarn stimmen.
        func neighbours(_ i: Int) -> Int {
            (i > 0 && left.count > 1 && keys[i - 1] == key(left[left.count - 2]) ? 1 : 0)
                + (i + 2 < keys.count && right.count > 1 && keys[i + 2] == key(right[1]) ? 1 : 0)
        }
        if let i = places.max(by: { neighbours($0) < neighbours($1) }) {
            left[left.count - 1] = core(left.last!) + words[i].dropFirst(core(words[i]).count)
            let opening = right[0].prefix { !$0.isLetter && !$0.isNumber }
            let word = core(words[i + 1]).drop { !$0.isLetter && !$0.isNumber }
            right[0] = String(opening) + String(word) + String(right[0].dropFirst(core(right[0]).count))
        }
        return (left + right).joined(separator: " ")
    }

    /// „brauchen wir. | Wer bis Freitag“ mit „brauchen wir bis Freitag“ an der Naht: „Wer“ hat niemand gesagt. Nur wenn auf
    /// beiden Seiten zwei Wörter hintereinander passen und genau eins übrig ist. Kommen die Wörter am Schnitt auch so
    /// nebeneinander vor, ist nichts übrig, sondern etwas wiederholt.
    private static func dropFragment(_ left: inout [String], _ right: inout [String], _ seam: [String]) {
        let a = left.map(key), b = right.map(key)
        func appears(_ words: [String]) -> Bool {
            words.allSatisfy { !$0.isEmpty } && seam.indices.contains { seam[$0...].starts(with: words) }
        }
        guard !appears([a.last!, b[0]]) else { return }
        if a.count >= 2, b.count >= 3, appears([a[a.count - 2], a[a.count - 1], b[1], b[2]]) {
            right.removeFirst()
        } else if a.count >= 3, b.count >= 2, appears([a[a.count - 3], a[a.count - 2], b[0], b[1]]) {
            left.removeLast()
        }
    }

    /// Das Wort ohne die Satzzeichen dahinter.
    private static func core(_ word: String) -> String {
        String(word[..<(word.lastIndex { $0.isLetter || $0.isNumber }.map(word.index(after:)) ?? word.startIndex)])
    }
    private static func key(_ word: String) -> String { word.lowercased().filter { $0.isLetter || $0.isNumber } }

    private static let frame = 480  // 30 ms

    /// Endet die Aufnahme in einer Pause? Dann war der Satz wohl zu Ende. Verglichen werden die letzten 0,3 s mit der
    /// Stimme in den 10 s davor.
    static func endsInPause(_ samples: [Float]) -> Bool {
        let recent = Array(samples.suffix(160_000)), tail = 4_800
        guard recent.count > 4 * tail else { return false }
        let levels = levels(of: recent, from: 0, to: recent.count)
        guard let end = levels.suffix(tail / frame).max(), let voice = levels.max() else { return false }
        return end < voice - 25
    }

    /// So viele Samples klingen nach Sprache: laut genug und deutlich über dem leisesten Stück. Gleichmäßiges Rauschen
    /// zählt nicht.
    static func voiced(in samples: [Float]) -> Int {
        let levels = levels(of: samples, from: 0, to: samples.count)
        guard let quietest = levels.min() else { return 0 }
        return levels.count { $0 > max(quietest + 15, -50) } * frame
    }

    /// Von der ersten bis zur letzten lauten Stelle, in Samples.
    static func spoken(in samples: [Float]) -> Int {
        let levels = levels(of: samples, from: 0, to: samples.count)
        guard let voice = levels.max(), let first = levels.firstIndex(where: { $0 > voice - 25 }),
              let last = levels.lastIndex(where: { $0 > voice - 25 }) else { return 0 }
        return (last - first + 1) * frame
    }

    /// Die Mitte der längsten Sprechpause. Ohne eine Pause die leiseste Stelle – dort zerfällt am ehesten kein Wort.
    static func pause(in samples: [Float], from lower: Int, to upper: Int) -> Int {
        let levels = levels(of: samples, from: lower, to: upper)
        guard let quietest = levels.min(), let loudest = levels.max() else { return upper }
        // Ruhig ist, was näher am leisesten Stück liegt als an der Stimme.
        let limit = quietest + (loudest - quietest) * 0.25
        var best = (length: 0, end: 0), run = 0
        for (i, level) in levels.enumerated() {
            run = level <= limit ? run + 1 : 0
            if run > 0, run >= best.length { best = (run, i + 1) }
        }
        return lower + (2 * best.end - best.length) * frame / 2
    }

    /// Lautstärke je Stück in dB.
    private static func levels(of samples: [Float], from lower: Int, to upper: Int) -> [Float] {
        samples.withUnsafeBufferPointer { all in
            stride(from: lower, through: upper - frame, by: frame).map { start in
                var power: Float = 0
                vDSP_measqv(all.baseAddress! + start, 1, &power, vDSP_Length(frame))
                return 10 * log10(power + 1e-10)
            }
        }
    }
}
