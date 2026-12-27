import CoreML
import Foundation

/// NVIDIA Parakeet TDT 0.6b v3 über Core ML. Der Encoder rechnet auf der Neural Engine: schnell, sparsam, und die GPU
/// bleibt frei. Das Modell liest 15 Sekunden auf einmal; Längeres teilt `Segments` vorher auf.
final class Parakeet: SpeechEngine {
    static let input = 240_000                // Samples, die das Modell auf einmal liest
    private static let margin = 8_000         // Stille davor und danach
    private static let samplesPerStep = 1_280 // 80 ms
    private static let blank = 8_192
    private static let width = 1_024          // Merkmale je Encoder-Schritt
    private static let stateWidth = 640
    private static let symbolsPerStep = 10    // gegen Endlosschleifen auf derselben Stelle

    private let preprocessor: MLModel
    private let encoder: Encoder
    private let decoder: MLModel
    private let joint: MLModel
    private let vocabulary: [String]
    /// Teile in lateinischer Schrift, dazu Ziffern und Zeichen. Bei kurzen Äußerungen rät Parakeet sonst auch Kyrillisch.
    private let usable: [Bool]

    init?(folder: URL) {
        // Dekodierer und Joint sind winzig und laufen je Wort mehrmals: Der Weg zur Neural Engine dauerte länger als das Rechnen.
        // Der Encoder kommt zuletzt: Solange macOS ihn übersetzt, lädt Core ML nichts anderes.
        guard let preprocessor = Self.load("Preprocessor", from: folder, on: .cpuOnly),
              let decoder = Self.load("Decoder", from: folder, on: .cpuOnly),
              let joint = Self.load("JointDecisionv3", from: folder, on: .cpuOnly),
              let data = try? Data(contentsOf: folder.appendingPathComponent("parakeet_v3_vocab.json")),
              let entries = try? JSONDecoder().decode([String: String].self, from: data),
              let encoder = Encoder(folder: folder) else { return nil }
        (self.preprocessor, self.encoder, self.decoder, self.joint) = (preprocessor, encoder, decoder, joint)
        vocabulary = (0..<Self.blank).map { (entries[String($0)] ?? "").replacingOccurrences(of: "▁", with: " ") }
        usable = vocabulary.map { !$0.hasPrefix("<") && $0.unicodeScalars.allSatisfy { !$0.properties.isAlphabetic || $0.value < 0x250 } }
    }

    /// Ein einzelnes „Ja“ ist zu kurz, um daran die Sprache zu erkennen – es würde leicht ein „Yeah“.
    private static let answers: [String: (likely: [String], unlikely: Set<String>)] = [
        "de": (["Ja", "Nein"], [" Ye", " ye"]), "en": (["Yes", "No"], []), "fr": (["Oui", "Non"], []),
        "it": (["Sì", "No"], []), "es": (["Sí", "No"], []),
    ]

    let window = Parakeet.input - 2 * Parakeet.margin
    let passCost: Int? = nil

    /// `words`: Namen und Begriffe aus dem Wörterbuch, die bei ähnlichem Klang den Vorzug bekommen. Die Sprache lässt sich
    /// bei Parakeet nicht einstellen, es erkennt sie selbst.
    func transcribe(_ samples: [Float], words: [String], language: String, cancellation: Cancellation?) -> String? {
        guard samples.count >= Self.samplesPerStep * 2 else { return "" }
        // Nur bei einem einzelnen Wort: In kurzen Sätzen würde sonst aus „Neun“ ein „Nein“.
        let answer = samples.count < 40_000 && Segments.spoken(in: samples) < 9_600 ? Self.answers[language] : nil
        let expectation = Expectation(words + (answer?.likely ?? []), notFirst: answer?.unlikely ?? [])
        let voiced = Double(Segments.voiced(in: samples)) / 16_000
        var best: String?
        // Selten hört Parakeet einen ganzen Abschnitt nicht, obwohl gesprochen wird. Ein wenig verschoben gelingt es meist.
        for shift in [0, 5_000, -5_000] {
            guard let text = autoreleasepool(invoking: { try? decode(samples, expectation, margin: Self.margin + shift) }) else { break }
            if text.count > best?.count ?? -1 { best = text }
            if voiced < 3 || Double(best!.split(separator: " ").count) > voiced * 0.7 { return best }
        }
        return best?.isEmpty == true ? Segments.gap : best
    }

    func detectLanguage(of samples: [Float]) -> String { "auto" }

    func polish(_ text: String, language: String) -> String { language == "de" ? GermanNumbers.digits(in: text) : text }

    private static func load(_ name: String, from folder: URL, on units: MLComputeUnits) -> MLModel? {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = units
        return try? MLModel(contentsOf: folder.appendingPathComponent(name + ".mlmodelc"), configuration: configuration)
    }

    func warmUp() {
        _ = transcribe([Float](repeating: 0, count: 16_000), words: [], language: "auto", cancellation: nil)
    }

    func close() {}

    private func decode(_ samples: [Float], _ expectation: Expectation, margin: Int) throws -> String {
        // Ohne die Stille am Rand versteht Parakeet sehr kurze Äußerungen deutlich schlechter.
        let spoken = min(samples.count, window)
        let audio = try MLMultiArray(shape: [1, NSNumber(value: Self.input)], dataType: .float32)
        audio.withUnsafeMutableBufferPointer(ofType: Float.self) { target, _ in
            target.initialize(repeating: 0)
            samples.withUnsafeBufferPointer { (target.baseAddress! + margin).update(from: $0.baseAddress!, count: spoken) }
        }
        let count = spoken + 2 * Self.margin
        let mel = try preprocessor.prediction(from: Self.features(["audio_signal": audio, "audio_length": Self.integer(count)]))
        let encoded = try encoder.prediction(from: Self.features(["mel": mel.array("mel"), "mel_length": mel.array("mel_length")]))
        let frames = try encoded.array("encoder")
        let length = min(try encoded.array("encoder_length")[0].intValue, frames.shape[2].intValue)

        // Wiederverwendete Eingaben: Je Wort kommen mehrere Aufrufe.
        let frame = try MLMultiArray(shape: [1, NSNumber(value: Self.width), 1], dataType: .float32)
        let target = try MLMultiArray(shape: [1, 1], dataType: .int32)
        let targetLength = try Self.integer(1)

        var hidden = try Self.emptyState(), cell = try Self.emptyState()
        func predict(after token: Int) throws -> MLMultiArray {
            target[0] = NSNumber(value: token)
            let output = try decoder.prediction(from: Self.features(["targets": target, "target_length": targetLength, "h_in": hidden, "c_in": cell]))
            hidden = try output.array("h_out")
            cell = try output.array("c_out")
            return try output.array("decoder")
        }

        var written = "", state = try predict(after: Self.blank), step = 0
        var open = expectation.beginnings(in: written)
        var symbols = 0, loaded = -1
        while step < length {
            if loaded != step {
                Self.copy(frames, step: step, to: frame)
                loaded = step
            }
            let decision = try joint.prediction(from: Self.features(["encoder_step": frame, "decoder_step": state]))
            var id = try decision.array("token_id")[0].intValue
            var skip = try decision.array("duration")[0].intValue
            if id == Self.blank {
                skip = max(1, skip)
            } else {
                if !usable[id] || !expectation.isEmpty { id = choose(try decision.array("top_k_ids"), try decision.array("top_k_logits"), id, expectation, open, isFirst: written.isEmpty) }
                written += vocabulary[id]
                state = try predict(after: id)
                open = expectation.beginnings(in: written)
                symbols += 1
                if skip == 0, symbols >= Self.symbolsPerStep { skip = 1 }
            }
            if skip > 0 { symbols = 0 }
            step += skip
        }
        return written.trimmingCharacters(in: .whitespaces)
    }

    /// Die beste brauchbare Vermutung. Erwartete Wörter bekommen einen Bonus – aber nur dort, wo ohnehin etwas gehört wurde.
    private func choose(_ ids: MLMultiArray, _ scores: MLMultiArray, _ best: Int, _ expectation: Expectation, _ open: [String],
                        isFirst: Bool) -> Int {
        var chosen = (id: best, score: -Float.infinity)
        for i in 0..<ids.count {
            let id = ids[i].intValue
            guard id < Self.blank, usable[id] else { continue }
            let score = scores[i].floatValue + expectation.bonus(for: vocabulary[id], after: open, isFirst: isFirst)
            if score > chosen.score { chosen = (id, score) }
        }
        return chosen.id
    }

    /// Schritt `step` aus [1, Merkmale, Schritte]. Core ML darf die Ausgabe mit Lücken ablegen, deshalb nach `strides`.
    private static func copy(_ frames: MLMultiArray, step: Int, to frame: MLMultiArray) {
        let stride = frames.strides[1].intValue, offset = step * frames.strides[2].intValue
        frame.withUnsafeMutableBufferPointer(ofType: Float.self) { target, _ in
            frames.withUnsafeBufferPointer(ofType: Float.self) { source in
                for i in 0..<width { target[i] = source[offset + i * stride] }
            }
        }
    }

    /// Der große Teil des Modells. Beim allerersten Laden – und nach jedem macOS-Update – übersetzt macOS ihn für die Neural
    /// Engine. Das dauert Sekunden, auf einem ausgelasteten Mac Minuten; so lange rechnet der Prozessor.
    private final class Encoder {
        private let folder: URL
        private let lock = NSLock()
        private var fast: MLModel?
        private var slow: MLModel?

        /// Erst der Prozessor, dann die Neural Engine: Gleichzeitig geladen, wartet Core ML mit beiden, bis alles übersetzt ist.
        init?(folder: URL) {
            self.folder = folder
            slow = Parakeet.load("Encoder", from: folder, on: .cpuOnly)
            guard slow != nil else { return nil }
            let loaded = DispatchSemaphore(value: 0)
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                // Auch der erste Durchlauf dauert länger – und zeigt, ob es klappt. Sonst bleibt es beim Prozessor.
                if let model = Parakeet.load("Encoder", from: folder, on: .cpuAndNeuralEngine), let empty = try? Self.empty(),
                   (try? model.prediction(from: empty)) != nil {
                    self?.use(model)
                }
                loaded.signal()
            }
            _ = loaded.wait(timeout: .now() + 1)  // ist es schon übersetzt, dauert es nur einen Augenblick
        }

        private func use(_ model: MLModel) { lock.withLock { (fast, slow) = (model, nil) } }

        func prediction(from input: MLFeatureProvider) throws -> MLFeatureProvider {
            if let fast = lock.withLock({ fast }) {
                if let result = try? fast.prediction(from: input) { return result }
                let model = Parakeet.load("Encoder", from: folder, on: .cpuOnly)
                lock.withLock { (self.fast, slow) = (nil, model) }
            }
            guard let slow = lock.withLock({ slow ?? fast }) else { throw CocoaError(.coderValueNotFound) }
            return try slow.prediction(from: input)
        }

        private static func empty() throws -> MLFeatureProvider {
            let mel = try MLMultiArray(shape: [1, 128, 1501], dataType: .float32)
            mel.withUnsafeMutableBufferPointer(ofType: Float.self) { p, _ in p.initialize(repeating: 0) }
            return try Parakeet.features(["mel": mel, "mel_length": Parakeet.integer(1501)])
        }
    }

    private static func emptyState() throws -> MLMultiArray {
        let state = try MLMultiArray(shape: [2, 1, NSNumber(value: stateWidth)], dataType: .float32)
        state.withUnsafeMutableBufferPointer(ofType: Float.self) { p, _ in p.initialize(repeating: 0) }
        return state
    }

    private static func features(_ arrays: [String: MLMultiArray]) throws -> MLDictionaryFeatureProvider {
        try MLDictionaryFeatureProvider(dictionary: arrays)
    }

    private static func integer(_ value: Int) throws -> MLMultiArray {
        let array = try MLMultiArray(shape: [1], dataType: .int32)
        array[0] = NSNumber(value: value)
        return array
    }
}

/// Zieht beim Dekodieren erwartete Wörter vor. Verglichen werden Buchstaben statt Wortschatz-Teile: So ist es egal, wie
/// Parakeet ein Wort zerlegt.
struct Expectation {
    /// Alle Anfänge der Wörter, mit dem Leerzeichen davor: „ M“, „ Me“, „ Mey“ …
    private let beginnings: Set<String>
    private let longest: Int
    private let notFirst: Set<String>

    /// `notFirst`: Wortteile, mit denen der Text wohl nicht anfängt.
    init(_ words: [String], notFirst: Set<String> = []) {
        self.notFirst = notFirst
        let phrases = words.filter { !$0.isEmpty }.map { " " + $0 }
        beginnings = Set(phrases.flatMap { phrase in phrase.indices.map { String(phrase[...$0]) } })
        longest = phrases.map(\.count).max() ?? 0
    }

    var isEmpty: Bool { beginnings.isEmpty && notFirst.isEmpty }

    /// Die angefangenen Wörter am Ende des Texts; „“ steht für ein neues.
    func beginnings(in written: String) -> [String] {
        guard !beginnings.isEmpty else { return [] }
        let end = (" " + written).suffix(longest)
        return [""] + end.indices.map { String(end[$0...]) }.filter(beginnings.contains)
    }

    /// Was ein Wortteil an Punkten dazubekommt: je mehr vom Wort dann dasteht, desto mehr. Die Werte sind gemessen –
    /// stärker, und Parakeet hört die Wörter auch dort, wo sie niemand gesagt hat.
    func bonus(for piece: String, after open: [String], isFirst: Bool) -> Float {
        if isFirst, notFirst.contains(piece) { return -8 }
        guard !piece.isEmpty else { return 0 }
        let matched = open.filter { beginnings.contains($0 + piece) }.map { $0.count + piece.count }.max() ?? 0
        return matched < 2 ? 0 : min(6, 2 + 0.75 * Float(matched - 1))
    }
}

private extension MLFeatureProvider {
    func array(_ name: String) throws -> MLMultiArray {
        guard let array = featureValue(for: name)?.multiArrayValue else { throw CocoaError(.coderValueNotFound) }
        return array
    }
}
