import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Der Zugang zum Sprachmodell dieses Macs. nil, wenn es hier keins gibt: vor macOS 26 oder auf einem Mac, der das Modell
/// von Apple nicht ausführen kann. Ob es gerade bereit ist, sagt `isReady` – Apple Intelligence lässt sich ein- und ausschalten.
enum TextModels {
    static let shared: (any TextModel)? = {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), AppleTextModel.isSupported { return AppleTextModel() }
        #endif
        return nil
    }()
}

/// Was Steno über `TextModel` hinaus braucht: vorher laden, lange Arbeit im Hintergrund, Platz.
protocol LocalTextModel: TextModel {
    /// Lädt das Modell, damit die erste Antwort nicht darauf wartet.
    func prepare(instruction: String)
    /// Wie `rewrite`, lässt aber jeder anderen Anfrage den Vortritt und fängt danach noch einmal an.
    func rewritePatiently(_ text: String, instruction: String) async throws -> String
    /// Wie `rewrite`, wirft aber einen Fehler, wenn die Antwort am Ende abgeschnitten ist: Sie ersetzt den Text eines Menschen.
    func rewriteCompletely(_ text: String, instruction: String) async throws -> String
    /// So viele Zeichen aus Anweisung, Text und Antwort zusammen passen sicher auf einmal hinein.
    var characterLimit: Int { get }
}

extension LocalTextModel {
    func rewriteCompletely(_ text: String, instruction: String) async throws -> String { try await rewrite(text, instruction: instruction) }
}

#if canImport(FoundationModels)
/// Das Modell von Apple Intelligence. Es gehört zu macOS, läuft auf dem Mac und braucht keinen Download. Die Variante auf
/// Apples Servern („Private Cloud Compute“) ist eine andere Klasse und wird hier nie benutzt.
@available(macOS 26.0, *)
final class AppleTextModel: LocalTextModel, @unchecked Sendable {
    /// `permissiveContentTransformations`: Es wird nur vorhandener Text umgeformt – ein Diktat über eine Verletzung oder einen
    /// Mordprozess soll nicht an einem Inhaltsfilter hängen bleiben.
    private let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
    private let turns = ModelTurns()
    private let lock = NSLock()
    private var prepared: (instruction: String, session: LanguageModelSession)?

    static var isSupported: Bool {
        if case .unavailable(.deviceNotEligible) = SystemLanguageModel.default.availability { return false }
        return true
    }

    var isReady: Bool { model.isAvailable }

    /// Ein Token sind in diesen Sprachen mindestens drei Zeichen.
    var characterLimit: Int { model.contextSize * 3 }

    func prepare(instruction: String) {
        guard isReady else { return }
        let session = LanguageModelSession(model: model, instructions: instruction)
        session.prewarm()
        lock.withLock { prepared = (instruction, session) }
    }

    func rewrite(_ text: String, instruction: String) async throws -> String {
        turns.begin()
        defer { turns.end() }
        return try await answer(text, instruction)
    }

    func rewriteCompletely(_ text: String, instruction: String) async throws -> String {
        turns.begin()
        defer { turns.end() }
        // Was neben Anweisung und Text noch Platz hat, mit etwas Luft.
        let limit = max(300, model.contextSize - (text.utf8.count + instruction.utf8.count) / 3 - 100)
        let reply = try await answer(text, instruction, limit: limit)
        var isCut = reply.count >= limit * 2
        if #available(macOS 26.4, *) { isCut = try await model.tokenCount(for: reply) >= limit - 2 }
        guard !isCut else { throw VoiceRewriter.Incomplete() }
        return reply
    }

    func rewritePatiently(_ text: String, instruction: String) async throws -> String {
        try await turns.patiently { try await self.answer(text, instruction) }
    }

    private func answer(_ text: String, _ instruction: String, limit: Int? = nil) async throws -> String {
        // Jede Anfrage bekommt eine eigene Sitzung: Sonst läse das Modell die vorigen Texte mit.
        let session = lock.withLock { () -> LanguageModelSession? in
            guard prepared?.instruction == instruction else { return nil }
            defer { prepared = nil }
            return prepared?.session
        } ?? LanguageModelSession(model: model, instructions: instruction)
        // Deckel gegen Endlosschleifen; auch eine deutlich längere Fassung passt noch hinein.
        let most = limit ?? min(2_000, 300 + text.utf8.count)
        #if compiler(>=6.4)
        let options = GenerationOptions(samplingMode: .greedy, maximumResponseTokens: most)
        #else  // Xcode 26 kennt nur den alten Namen.
        let options = GenerationOptions(sampling: .greedy, maximumResponseTokens: most)
        #endif
        return try await session.respond(to: text, options: options).content
    }
}
#endif

/// Apples Modell beantwortet eine Anfrage nach der anderen. Während eine lange Zusammenfassung läuft, müsste ein Diktat
/// zehn Sekunden warten – deshalb tritt sie zurück und setzt danach neu an. Ein Abbruch macht das Modell sofort frei.
final class ModelTurns: @unchecked Sendable {
    private let lock = NSLock()
    private var urgent = 0
    private var patient: [UUID: Task<String, Error>] = [:]
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func begin() {
        let interrupted = lock.withLock {
            urgent += 1
            defer { patient = [:] }
            return patient.values
        }
        interrupted.forEach { $0.cancel() }
    }

    func end() {
        let ready = lock.withLock {
            urgent -= 1
            guard urgent == 0 else { return [CheckedContinuation<Void, Never>]() }
            defer { waiting = [] }
            return waiting
        }
        ready.forEach { $0.resume() }
    }

    func patiently(_ work: @escaping @Sendable () async throws -> String) async throws -> String {
        let id = UUID()
        while true {
            try Task.checkCancellation()
            let task = lock.withLock { () -> Task<String, Error>? in
                guard urgent == 0 else { return nil }
                let task = Task { try await work() }
                patient[id] = task
                return task
            }
            guard let task else {
                await withCheckedContinuation { turn in
                    let free = lock.withLock {
                        if urgent > 0 { waiting.append(turn) }
                        return urgent == 0
                    }
                    if free { turn.resume() }
                }
                continue
            }
            let result = await withTaskCancellationHandler { await task.result } onCancel: { task.cancel() }
            let finished = lock.withLock { patient.removeValue(forKey: id) != nil }
            // Unterbrochen: noch einmal. Ist die Antwort trotzdem fertig geworden, umso besser.
            if case .failure = result, !finished { continue }
            return try result.get()
        }
    }
}
