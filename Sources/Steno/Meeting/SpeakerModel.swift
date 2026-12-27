import Accelerate
import CoreML
import Foundation

/// Hört heraus, wann welche Stimme spricht – ohne zu wissen, wem sie gehört.
protocol VoiceTracking: AnyObject {
    /// Der Ton einer Quelle, lückenlos hintereinander: 16 kHz, mono.
    func append(_ samples: [Float])
    /// Wer in diesem Bereich spricht, in Samples seit dem ersten `append`. Der Ton muss schon da sein.
    func voices(in samples: Range<Int>) -> VoiceActivity
}

/// Je 10 ms und Stimme die Wahrscheinlichkeit, dass sie gerade spricht. Die Stimmen sind nach ihrem ersten Auftritt nummeriert.
struct VoiceActivity: Equatable {
    static let voices = 8
    static let samplesPerFrame = 160

    /// Bild für Bild je acht Werte.
    var values: [Float]

    var count: Int { values.count / Self.voices }
    subscript(frame: Int, voice: Int) -> Float { values[frame * Self.voices + voice] }
}

/// Führt Buch über den Ton: sammelt Merkmale, fragt das Modell und behält die Antworten, bis ein Abschnitt fertig ist.
///
/// Nicht threadsicher – alle Aufrufe kommen von derselben Queue.
final class VoiceStream: VoiceTracking {
    static let framesPerStep = 8        // 10-ms-Bilder je Schritt von 80 ms
    static let core = 128 * framesPerStep    // so viel nimmt das Modell auf einmal, 10,24 s …
    static let ahead = 4 * framesPerStep     // … und so viel hört es voraus, wenn schon mehr da ist

    /// Merkmale von `frames` Bildern, davon gehören die ersten `core` zu diesem Schritt. Liefert dafür je Bild acht Werte.
    typealias Listening = (_ features: [Float], _ frames: Int, _ core: Int) throws -> [Float]

    private let listen: Listening
    private let sound = MelFeatures()
    /// Merkmale, die noch nicht durch das Modell gingen.
    private var pending: [Float] = []
    private var activity: [Float] = []
    /// Nummer des ersten Bilds in `activity`; was schon abgefragt wurde, wird vergessen.
    private var firstFrame = 0

    init(_ listen: @escaping Listening) { self.listen = listen }

    func append(_ samples: [Float]) {
        pending += sound.append(samples)
        while pending.count >= (Self.core + Self.ahead) * MelFeatures.bands { step(Self.core, ahead: Self.ahead) }
        // Schweigen alle lange, fragt niemand danach – ein Abschnitt reicht aber nie weiter zurück als zwanzig Sekunden.
        let old = activity.count / VoiceActivity.voices - 6_000
        if old > 0 {
            activity.removeFirst(old * VoiceActivity.voices)
            firstFrame += old
        }
    }

    func voices(in samples: Range<Int>) -> VoiceActivity {
        let first = samples.lowerBound / VoiceActivity.samplesPerFrame
        let end = samples.upperBound / VoiceActivity.samplesPerFrame
        while firstFrame + activity.count / VoiceActivity.voices < end {
            // Das Modell zählt in Schritten von 80 ms. Der angebrochene letzte bleibt liegen, sonst verschöbe sich alles danach.
            let ready = pending.count / MelFeatures.bands
            let core = min(Self.core, ready / Self.framesPerStep * Self.framesPerStep)
            guard core > 0 else { break }
            step(core, ahead: min(Self.ahead, ready - core))
        }
        let known = firstFrame..<firstFrame + activity.count / VoiceActivity.voices
        var values = [Float](repeating: 0, count: max(0, end - first) * VoiceActivity.voices)
        for frame in max(first, known.lowerBound)..<max(first, known.lowerBound, min(end, known.upperBound)) {
            for voice in 0..<VoiceActivity.voices {
                values[(frame - first) * VoiceActivity.voices + voice] = activity[(frame - known.lowerBound) * VoiceActivity.voices + voice]
            }
        }
        let done = min(max(first - known.lowerBound, 0), known.count)
        activity.removeFirst(done * VoiceActivity.voices)
        firstFrame += done
        return VoiceActivity(values: values)
    }

    private func step(_ core: Int, ahead: Int) {
        let used = (core + ahead) * MelFeatures.bands
        let found = autoreleasepool { try? listen(Array(pending[..<used]), core + ahead, core) }
        // Scheitert ein Schritt, weiß für diese Sekunden niemand, wer spricht: Dort steht dann „Andere“.
        activity += found ?? [Float](repeating: 0, count: core * VoiceActivity.voices)
        pending.removeFirst(core * MelFeatures.bands)
    }
}

/// NVIDIA Nemotron 3 Diarization über Core ML: unterscheidet bis zu acht Stimmen im laufenden Ton.
///
/// Das Modell merkt sich im Arbeitsspeicher kurze Ausschnitte jeder Stimme, um sie wiederzuerkennen. Dieser Merker lebt
/// genau so lange wie dieses Objekt, also ein Meeting oder eine Aufnahme. Er wird nie gespeichert und nie weitergegeben.
///
/// Der Ablauf um das Modell herum – Merkmale, Warteschlange, Auswahl der Ausschnitte – folgt NVIDIAs NeMo in der Fassung
/// von FluidAudio (beide Apache-2.0, siehe THIRD_PARTY_NOTICES.md). Anders als dort darf ein Schritt beliebig kurz sein:
/// So steht am Ende jedes Abschnitts fest, wer gesprochen hat, statt erst zehn Sekunden später.
final class SpeakerModel {
    private static let width = 512              // Merkmale je Schritt von 80 ms
    private static let queueCapacity = 40       // Schritte, die noch auf ihre Auswahl warten
    private static let memoryCapacity = 264     // Schritte im Merker, für alle Stimmen zusammen

    private let model: MLModel
    private let silence: [Float]

    // Der Merker und davor die Warteschlange, je Schritt 512 Werte.
    private var memory: [Float] = []
    private var queue: [Float] = []
    /// Wer im Merker spricht. Gilt ab der ersten Auswahl; vorher sagt es das Modell bei jedem Aufruf neu.
    private var memoryVoices: [Float]?

    /// `folder` enthält die Dateien aus `SpeakerModelFiles`. Gerechnet wird auf der Neural Engine: Die GPU gehört Whisper,
    /// damit ein Diktat während eines Meetings nicht warten muss.
    init(folder: URL, units: MLComputeUnits = .cpuAndNeuralEngine) throws {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = units
        model = try MLModel(contentsOf: folder.appendingPathComponent(SpeakerModelFiles.model), configuration: configuration)
        silence = try Data(contentsOf: folder.appendingPathComponent(SpeakerModelFiles.silence)).withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        guard silence.count == Self.width else { throw CocoaError(.fileReadCorruptFile) }
    }

    /// Siehe `VoiceStream.Listening`. Schreibt dabei Warteschlange und Merker fort.
    func listen(_ features: [Float], frames: Int, core coreFrames: Int) throws -> [Float] {
        let voices = VoiceActivity.voices, width = Self.width, core = coreFrames / VoiceStream.framesPerStep
        let remembered = memory.count / width, queued = queue.count / width
        let output = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: [
            "chunk": Self.array(features, [1, VoiceStream.core + VoiceStream.ahead, MelFeatures.bands]), "chunk_lengths": Self.length(frames),
            "spkcache": Self.array(memory, [1, Self.memoryCapacity, width]), "spkcache_lengths": Self.length(remembered),
            "fifo": Self.array(queue, [1, Self.queueCapacity, width]), "fifo_lengths": Self.length(queued),
        ]))
        // Ausgabe hintereinander: Merker, Warteschlange, neuer Ton.
        let coarse = try Self.floats(output, "speaker_preds")
        let fine = try Self.floats(output, "speaker_preds_10ms")
        let encoded = try Self.floats(output, "chunk_pre_encode_embs")
        let start = remembered + queued

        let steps = queue + encoded[..<(core * width)]
        let stepVoices = Array(coarse[(remembered * voices)..<((start + core) * voices)])
        let total = queued + core
        // Läuft die Warteschlange über, wandert mindestens eine volle Ladung in den Merker.
        let moved = total > Self.queueCapacity ? min(total, max(Self.queueCapacity, total - Self.queueCapacity)) : 0
        queue = Array(steps[(moved * width)...])
        if moved > 0 {
            let candidates = memory + steps[..<(moved * width)]
            let candidateVoices = (memoryVoices ?? Array(coarse[..<(remembered * voices)])) + stepVoices[..<(moved * voices)]
            if remembered + moved > Self.memoryCapacity {
                (memory, memoryVoices) = Self.select(candidates, candidateVoices, silence: silence)
            } else {
                memory = candidates
            }
        }
        let first = start * VoiceStream.framesPerStep * voices
        return Array(fine[first..<(first + coreFrames * voices)])
    }

    // MARK: Merker

    /// Behält je Stimme die Schritte, in denen sie am deutlichsten und möglichst allein spricht.
    static func select(_ steps: [Float], _ probabilities: [Float], silence: [Float]) -> (steps: [Float], voices: [Float]) {
        let voices = VoiceActivity.voices, count = probabilities.count / voices
        let share = memoryCapacity / voices - 1  // je Stimme; einer der Plätze bleibt Stille
        let floor: Float = 0.25, unused = -Float.infinity

        var scores = [Float](repeating: 0, count: count * voices)
        for step in 0..<count {
            let row = probabilities[(step * voices)..<((step + 1) * voices)]
            let alone = row.reduce(0) { $0 + log(max(1 - $1, floor)) }
            for (voice, p) in row.enumerated() {
                scores[step * voices + voice] = p > 0.5 ? log(max(p, floor)) - log(max(1 - p, floor)) + alone + log(2) : unused
            }
        }
        for voice in 0..<voices {
            let own = stride(from: voice, to: scores.count, by: voices)
            if own.lazy.filter({ scores[$0] > 0 }).count >= share / 2 {  // genug klare Stellen: die unklaren braucht es nicht
                for index in own where scores[index] <= 0 { scores[index] = unused }
            }
            for index in own where index / voices >= memoryCapacity { scores[index] += 0.05 }  // Neues leicht bevorzugt
            for (places, bonus) in [(share * 3 / 4, 2 * log(Float(2))), (share * 3 / 2, log(Float(2)))] {
                let best = own.filter { scores[$0] != unused }.sorted { (scores[$0], $1) > (scores[$1], $0) }.prefix(places)
                for index in best { scores[index] += bonus }
            }
        }

        // Die besten Plätze, danach wieder in der Reihenfolge Stimme für Stimme, Zeit für Zeit; übrige Plätze sind Stille.
        let rows = count + 1
        var places = (0..<voices).map { (score: Float.infinity, place: $0 * rows + count) }
        for index in scores.indices where scores[index] != unused {
            places.append((scores[index], index % voices * rows + index / voices))
        }
        let kept = places.sorted { ($0.score, $1.place) > ($1.score, $0.place) }.prefix(memoryCapacity).map(\.place).sorted()
        var chosen: [Float] = [], chosenVoices: [Float] = []
        chosen.reserveCapacity(memoryCapacity * width)
        for step in kept.map({ $0 % rows }) + [Int](repeating: count, count: memoryCapacity - kept.count) {
            chosen += step < count ? steps[(step * width)..<((step + 1) * width)] : silence[...]
            chosenVoices += step < count ? probabilities[(step * voices)..<((step + 1) * voices)] : [Float](repeating: 0, count: voices)[...]
        }
        return (chosen, chosenVoices)
    }

    // MARK: Core ML

    /// Der Rest bis zur festen Größe bleibt null.
    private static func array(_ values: [Float], _ shape: [Int]) throws -> MLMultiArray {
        let array = try MLMultiArray(shape: shape.map { NSNumber(value: $0) }, dataType: .float16)
        array.withUnsafeMutableBytes { bytes, _ in
            let target = bytes.bindMemory(to: Float16.self)
            target.initialize(repeating: 0)
            guard !values.isEmpty else { return }  // Accelerate bricht bei null Werten ab
            var part = UnsafeMutableBufferPointer(rebasing: target[..<values.count])
            vDSP.convertElements(of: values, to: &part)
        }
        return array
    }

    private static func length(_ value: Int) throws -> MLMultiArray {
        let array = try MLMultiArray(shape: [1], dataType: .int32)
        array[0] = NSNumber(value: value)
        return array
    }

    /// Zeile für Zeile, denn Core ML füllt Zeilen gern bis zu einer runden Länge auf. Zu Fuß, weil `MLShapedArray` halbe
    /// Genauigkeit erst ab macOS 15 kennt.
    private static func floats(_ output: MLFeatureProvider, _ name: String) throws -> [Float] {
        guard let array = output.featureValue(for: name)?.multiArrayValue, array.dataType == .float16, array.shape.count == 3
        else { throw CocoaError(.coderValueNotFound) }
        let (rows, columns) = (array.shape[1].intValue, array.shape[2].intValue)
        let (down, across) = (array.strides[1].intValue, array.strides[2].intValue)
        return array.withUnsafeBytes { bytes in
            let source = bytes.bindMemory(to: Float16.self)
            var result = [Float](repeating: 0, count: rows * columns)
            for row in 0..<rows {
                for column in 0..<columns { result[row * columns + column] = Float(source[row * down + column * across]) }
            }
            return result
        }
    }
}

/// Lautstärke in 128 Tonhöhen, alle 10 ms – so, wie NVIDIAs Modelle den Ton erwarten.
final class MelFeatures {
    static let bands = 128
    private static let size = 512, hop = 160, window = 400, bins = size / 2 + 1

    private let fft = try! vDSP.DiscreteFourierTransform(count: size, direction: .forward, transformType: .complexComplex, ofType: Float.self)
    private let hann = (0..<window).map { 0.5 * (1 - cos(2 * Float.pi * Float($0) / Float(window - 1))) }
    private let filters = MelFeatures.makeFilters()
    /// Vorbetonter Ton ab dem Anfang des nächsten Fensters. Das erste Fenster liegt zur Hälfte vor der Aufnahme.
    private var samples = [Float](repeating: 0, count: size / 2)
    private var last: Float = 0

    /// Alle Bilder, deren Fenster mit diesem Ton voll ist, hintereinander zu je 128 Werten.
    func append(_ new: [Float]) -> [Float] {
        for sample in new {  // Höhen betonen
            samples.append(sample - 0.97 * last)
            last = sample
        }
        guard samples.count >= Self.size else { return [] }
        let count = (samples.count - Self.size) / Self.hop + 1
        var result: [Float] = []
        result.reserveCapacity(count * Self.bands)
        var frame = [Float](repeating: 0, count: Self.size), energy = [Float](repeating: 0, count: Self.bins)
        let nothing = [Float](repeating: 0, count: Self.size)
        let margin = (Self.size - Self.window) / 2
        for index in 0..<count {
            let start = index * Self.hop + margin
            frame.replaceSubrange(margin..<(margin + Self.window), with: vDSP.multiply(samples[start..<(start + Self.window)], hann))
            let (real, imaginary) = fft.transform(real: frame, imaginary: nothing)
            for bin in 0..<Self.bins { energy[bin] = real[bin] * real[bin] + imaginary[bin] * imaginary[bin] }
            for filter in filters {
                result.append(log(vDSP.dot(filter.weights, energy[filter.bins]) + 0x1p-24))
            }
        }
        samples.removeFirst(count * Self.hop)
        return result
    }

    /// Dreiecke auf der Mel-Skala nach Slaney: unter 1000 Hz gleichmäßig, darüber logarithmisch.
    private static func makeFilters() -> [(bins: Range<Int>, weights: [Float])] {
        let step: Float = 200.0 / 3, growth = log(Float(6.4)) / 27, knee: Float = 1000 / step
        let top = knee + log(8) / growth  // 8000 Hz
        let edges = (0..<(bands + 2)).map { index -> Float in
            let mel = Float(index) * top / Float(bands + 1)
            return mel < knee ? mel * step : 1000 * exp((mel - knee) * growth)
        }
        return (0..<bands).map { band in
            let (low, middle, high) = (edges[band], edges[band + 1], edges[band + 2])
            let weights = (0..<bins).map { bin -> Float in
                let hertz = Float(bin) * 16_000 / Float(size)
                return max(0, min((hertz - low) / (middle - low), (high - hertz) / (high - middle))) * 2 / (high - low)
            }
            let first = weights.firstIndex { $0 > 0 } ?? 0, end = (weights.lastIndex { $0 > 0 } ?? 0) + 1
            return (first..<end, Array(weights[first..<end]))
        }
    }
}
