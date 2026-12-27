import Foundation
import whisper

/// Ein Whisper-Modell über whisper.cpp mit Metal.
final class WhisperEngine: SpeechEngine {
    /// Whisper liest 30 Sekunden auf einmal und teilt Längeres auch selbst ein.
    let window = 29 * 16_000
    /// Gemessen: Ein Durchlauf dauert rund 0,5 s und dazu 0,03 s je Sekunde Ton.
    let passCost: Int? = 15 * 16_000
    private static let ownWindow = 30 * 16_000

    private var context: OpaquePointer?
    private let model: String
    private let voiceDetector: String?
    private let threads = Int32(max(2, min(8, ProcessInfo.processInfo.activeProcessorCount - 2)))
    private static let minimumSamples = 17_600      // whisper.cpp verlangt gut eine Sekunde Audio

    init?(model: String, voiceDetector: String?) {
        whisper_log_set({ _, _, _ in }, nil)
        guard let context = Self.open(model) else { return nil }
        self.context = context
        self.model = model
        self.voiceDetector = voiceDetector
    }

    private static func open(_ model: String) -> OpaquePointer? {
        var params = whisper_context_default_params()
        params.use_gpu = true
        params.flash_attn = true
        return whisper_init_from_file_with_params(model, params)
    }

    deinit { close() }

    /// Sonst bricht ggml-metal beim Beenden der App mit einem Assert ab.
    func close() {
        if let context { whisper_free(context) }
        context = nil
    }

    /// Nach einem Fehler der Grafikkarte (etwa bei vollem Speicher) lehnt whisper.cpp alles Weitere ab. Dann hilft nur, das
    /// Modell neu zu öffnen – einmal, danach gilt der Fehler.
    private func recovering<Result>(_ cancellation: Cancellation? = nil, _ work: (OpaquePointer) -> Result?) -> Result? {
        if let context, let result = work(context) { return result }
        guard cancellation?.isCancelled != true else { return nil }
        close()
        context = Self.open(model)
        return context.flatMap(work)
    }

    func warmUp() { _ = context.flatMap { run([], prompt: "", language: "de", cancellation: nil, $0) } }

    func transcribe(_ samples: [Float], words: [String], language: String, cancellation: Cancellation?) -> String? {
        recovering(cancellation) {
            run(samples, prompt: words.isEmpty ? "" : words.joined(separator: ", ") + ".", language: language, cancellation: cancellation, $0)
        }
    }

    func detectLanguage(of samples: [Float]) -> String {
        recovering { likelyLanguage(samples + [Float](repeating: 0, count: max(0, Self.minimumSamples - samples.count)), $0) } ?? "de"
    }

    func polish(_ text: String, language: String) -> String { text }

    private func run(_ samples: [Float], prompt: String, language: String, cancellation: Cancellation?,
                     _ context: OpaquePointer) -> String? {
        let audio = samples + [Float](repeating: 0, count: max(0, Self.minimumSamples - samples.count))
        let detector = samples.isEmpty ? nil : voiceDetector  // beim Aufwärmen soll auch die Stille durch den Encoder

        var params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)
        params.n_threads = threads
        params.no_context = true
        // Teilt Whisper selbst ein, setzt mit Zeitmarken jedes Fenster am letzten Satzende an statt mitten im Wort. Das
        // Wörterbuch gilt dann in jedem Fenster, der Text des vorigen nicht: Ein Verhörer soll sich nicht fortsetzen.
        params.no_timestamps = audio.count <= Self.ownWindow
        if audio.count > Self.ownWindow {
            params.carry_initial_prompt = true
            params.n_max_text_ctx = prompt.isEmpty ? 0 : tokenCount(prompt, context) + 1
        }
        params.suppress_nst = true
        params.print_progress = false
        params.print_realtime = false
        params.print_timestamps = false
        params.vad = detector != nil
        // Wird das Ergebnis nicht mehr gebraucht, macht Whisper beim nächsten Schritt Schluss.
        if let cancellation {
            params.abort_callback = { Unmanaged<Cancellation>.fromOpaque($0!).takeUnretainedValue().isCancelled }
            params.abort_callback_user_data = Unmanaged.passUnretained(cancellation).toOpaque()
        }

        let status = language.withCString { lang in
            prompt.withCString { promptText in
                (detector ?? "").withCString { detectorPath in
                    params.language = lang
                    params.initial_prompt = prompt.isEmpty ? nil : promptText
                    params.vad_model_path = detector == nil ? nil : detectorPath
                    return audio.withUnsafeBufferPointer { whisper_full(context, params, $0.baseAddress, Int32($0.count)) }
                }
            }
        }
        guard status == 0 else { return nil }
        return (0..<whisper_full_n_segments(context))
            .compactMap { whisper_full_get_segment_text(context, $0).map { String(cString: $0) } }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private func tokenCount(_ text: String, _ context: OpaquePointer) -> Int32 {
        var tokens = [whisper_token](repeating: 0, count: 1024)
        return abs(whisper_tokenize(context, text, &tokens, Int32(tokens.count)))  // negativ: Puffer zu klein
    }

    /// Wahrscheinlichste Sprache unter den gängigen – freie Erkennung liegt bei kurzen Schnipseln gern daneben.
    /// Kostet einen zusätzlichen Encoder-Durchlauf.
    private func likelyLanguage(_ audio: [Float], _ context: OpaquePointer) -> String? {
        let converted = audio.withUnsafeBufferPointer { whisper_pcm_to_mel(context, $0.baseAddress, Int32($0.count), threads) }
        var probabilities = [Float](repeating: 0, count: Int(whisper_lang_max_id()) + 1)
        guard converted == 0, whisper_lang_auto_detect(context, 0, threads, &probabilities) >= 0 else { return nil }
        return SpeechLanguage.detectable.max { probabilities[Int(whisper_lang_id($0))] < probabilities[Int(whisper_lang_id($1))] }
    }
}
