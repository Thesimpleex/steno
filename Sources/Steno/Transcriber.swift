import Foundation
import os

/// Reiht alle Umwandlungen für das geladene Modell auf: Diktate zuerst, dann der Live-Text, dann Meetings und Aufnahmen.
/// Die Modelle sind nicht threadsicher, deshalb läuft jeder Aufruf auf derselben seriellen Queue.
final class Transcriber {
    private let queue = DispatchQueue(label: "steno.transcriber", qos: .userInitiated)
    /// Meeting-Abschnitte stehen hier an – so liegt immer höchstens einer vor einem Diktat auf `queue`.
    private let background = DispatchQueue(label: "steno.transcriber.background", qos: .utility)
    /// Diktate, die anstehen oder laufen. Solange es eins gibt, fängt kein Meeting-Abschnitt an.
    private let dictations = DispatchGroup()
    private var engine: SpeechEngine?
    /// Fertige Abschnitte und Nahtstellen des letzten Diktats, nach ihrem Ton. Nur auf `queue`.
    private var finished: [Int: String] = [:]
    private var spoken: (key: Int, language: String)?
    private var forgetting: DispatchWorkItem?

    /// `model`: eine ggml-Datei für Whisper oder ein Ordner mit Parakeet.
    convenience init?(model: URL, voiceDetector: String?) {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: model.path, isDirectory: &isFolder) else { return nil }
        let engine: SpeechEngine? = isFolder.boolValue ? Parakeet(folder: model) : WhisperEngine(model: model.path, voiceDetector: voiceDetector)
        guard let engine else { return nil }
        self.init(engine: engine)
    }

    init(engine: SpeechEngine) {
        self.engine = engine
        queue.async { engine.warmUp() }
    }

    /// `cancellation`: wird sie ausgelöst, bevor die Umwandlung an der Reihe ist, entfällt sie („“ als Ergebnis).
    func transcribe(_ samples: [Float], words: [String], language: String, cancellation: Cancellation? = nil,
                    completion: @escaping (String) -> Void) {
        dictations.enter()
        queue.async {
            defer { self.dictations.leave() }
            guard cancellation?.isCancelled != true else { return completion("") }
            completion(self.run(samples, words: words, language: language, cancellation: cancellation, reuse: true))
            self.forgetSoon()
        }
    }

    /// Der Text einer noch laufenden Aufnahme, für die Anzeige, und wie lange das Modell gerechnet hat. nil, wenn er nicht
    /// mehr gebraucht wird oder das Modell gerade wechselt.
    /// `finishedOnly`: nur die Abschnitte, an denen sich nichts mehr ändert – damit nach der Aufnahme weniger zu tun ist.
    func preview(_ samples: [Float], words: [String], language: String, finishedOnly: Bool, cancellation: Cancellation,
                 completion: @escaping (String?, TimeInterval) -> Void) {
        dictations.enter()
        queue.async {
            defer { self.dictations.leave() }
            guard !cancellation.isCancelled, self.engine != nil else { return completion(nil, 0) }
            self.forgetting?.cancel()
            let start = Date.now
            let text = self.run(samples, words: words, language: language, cancellation: cancellation, reuse: true, finishedOnly: finishedOnly, isEnd: false)
            completion(cancellation.isCancelled ? nil : text, Date.now.timeIntervalSince(start))
        }
    }

    /// Für Meetings. Ein Diktat geht immer vor: Der Abschnitt fängt erst an, wenn keins mehr ansteht – und weil
    /// Abschnitte höchstens 20 s lang sind, wartet ein Diktat höchstens auf einen. Das Ergebnis kommt auf einer
    /// Hintergrund-Queue; nil heißt, das Modell wurde vorher geschlossen (Modellwechsel).
    func transcribeBackground(_ samples: [Float], words: [String], language: String,
                              completion: @escaping (String?) -> Void) {
        background.async {
            self.dictations.wait()
            completion(self.queue.sync {
                self.engine == nil ? nil : self.run(samples, words: words, language: language)
            })
        }
    }

    func transcribeNow(_ samples: [Float], words: [String], language: String) -> String {
        queue.sync { run(samples, words: words, language: language) }
    }

    /// Vor dem Beenden aufrufen. Wartet, falls gerade noch eine Umwandlung läuft.
    func close() {
        queue.sync {
            engine?.close()
            engine = nil
            finished = [:]
            spoken = nil
        }
    }

    private static let seam = 4 * 16_000  // so viel Ton vor und nach einem Schnitt entscheidet über das Satzzeichen

    /// Wandelt Abschnitt für Abschnitt um. Im letzten kann noch etwas dazukommen; die davor bleiben, wie sie sind, und
    /// werden mit `reuse` nur einmal umgewandelt. Einen angefangenen davon bricht nichts ab: Er wird noch gebraucht – außer
    /// das Modell ist mit der ganzen Aufnahme am Stück womöglich schneller.
    private func run(_ samples: [Float], words: [String], language: String, cancellation: Cancellation? = nil,
                     reuse: Bool = false, finishedOnly: Bool = false, isEnd: Bool = true) -> String {
        guard let engine else { return "" }
        var used: Set<Int> = []
        let segments = Segments.split(samples, window: engine.window)
        if finishedOnly, segments.count == 1 { return "" }
        let language = language == "auto" ? spokenLanguage(in: samples, segments, engine, reuse: reuse) : language
        func text(_ range: Range<Int>, isFinal: Bool) -> String? {
            let part = Array(samples[range])
            guard reuse, isFinal else { return engine.transcribe(part, words: words, language: language, cancellation: cancellation) }
            let key = Self.key(part, words, language)
            used.insert(key)
            if finished[key] == nil { finished[key] = engine.transcribe(part, words: words, language: language, cancellation: engine.passCost == nil ? nil : cancellation) }
            return finished[key]
        }

        if isEnd, segments.count > 1, let passCost = engine.passCost {
            // Was noch zu tun wäre: die Abschnitte und Nähte, die nicht schon fertig sind – oder alles am Stück.
            let seams = segments.dropFirst().map { max(0, $0.lowerBound - Self.seam)..<min(samples.count, $0.lowerBound + Self.seam) }
            let missing = (segments + seams).filter { finished[Self.key(Array(samples[$0]), words, language)] == nil }
            let windows = (samples.count + engine.window - 1) / engine.window
            if samples.count + windows * passCost <= missing.reduce(0, { $0 + $1.count + passCost }) {
                let text = engine.transcribe(samples, words: words, language: language, cancellation: cancellation)
                return cancellation?.isCancelled == true ? "" : engine.polish(text ?? Segments.gap, language: language)
            }
        }

        var whole = ""
        for (i, segment) in segments.enumerated() {
            let isOpen = i == segments.count - 1, cut = segment.lowerBound
            let around = max(0, cut - Self.seam)..<min(samples.count, cut + Self.seam), isSeamFinal = cut + Self.seam <= samples.count
            guard cancellation?.isCancelled != true else { return "" }
            let seam = i > 0 && (isSeamFinal || !finishedOnly) ? text(around, isFinal: isSeamFinal) : nil
            guard cancellation?.isCancelled != true else { return "" }
            if isOpen, finishedOnly { break }
            // Eine Lücke soll man sehen. Beim nächsten Mal wird der Abschnitt noch einmal versucht.
            whole = Segments.join(whole, text(segment, isFinal: !isOpen) ?? Segments.gap, seam: seam)
        }
        guard cancellation?.isCancelled != true else { return "" }
        if reuse { finished = finished.filter { used.contains($0.key) } }  // ohne die der Aufnahme davor
        return engine.polish(whole, language: language)
    }

    /// Eine Sprache für die ganze Aufnahme: An einem kurzen Rest wie „Danke“ wäre sie nicht zu erkennen, an Stille auch nicht.
    /// Es zählt der erste Abschnitt, in dem jemand spricht.
    private func spokenLanguage(in samples: [Float], _ segments: [Range<Int>], _ engine: SpeechEngine, reuse: Bool) -> String {
        guard let i = segments.firstIndex(where: { Segments.voiced(in: Array(samples[$0])) >= 16_000 }) ?? segments.indices.first
        else { return "auto" }
        let part = Array(samples[segments[i]]), key = Self.key(part, [], "")
        if reuse, let known = spoken, known.key == key { return known.language }
        let language = engine.detectLanguage(of: part)
        if reuse, i < segments.count - 1 { spoken = (key, language) }  // im letzten kommt noch etwas dazu
        return language
    }

    /// Ist das Diktat zu Ende, bleibt nichts davon im Speicher liegen – außer für den Augenblick, in dem es noch
    /// weitergehen kann.
    func recordingEnded() {
        queue.async { self.forgetSoon() }
    }

    private func forgetSoon() {
        forgetting?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.finished = [:]
            self?.spoken = nil
        }
        forgetting = work
        queue.asyncAfter(deadline: .now() + 15, execute: work)
    }

    private static func key(_ samples: [Float], _ words: [String], _ language: String) -> Int {
        var hasher = Hasher()
        samples.withUnsafeBytes { hasher.combine(bytes: $0) }
        hasher.combine(words)
        hasher.combine(language)
        return hasher.finalize()
    }
}

/// Lässt eine noch nicht begonnene Umwandlung ausfallen – etwa eine vorgezogene, die nicht mehr gebraucht wird.
final class Cancellation: @unchecked Sendable {
    private let flag = OSAllocatedUnfairLock(initialState: false)
    var isCancelled: Bool { flag.withLock { $0 } }
    func cancel() { flag.withLock { $0 = true } }
}
