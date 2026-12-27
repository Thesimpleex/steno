import AppKit
@testable import Steno

/// Attrappen für die Tests rund um Diktierbefehle und „Ändern per Stimme“: kein Mikrofon, kein Whisper, kein Modell.
final class SilentMicrophone: DictationMicrophone {
    var onLevel: ((Float) -> Void)?
    var onListening: (() -> Void)?
    var onFailure: ((Error) -> Void)?
    var samples: [Float] = []
    var isIncomplete = false
    private(set) var isRunning = false

    func startInBackground() { isRunning = true }
    func snapshot() -> [Float] { samples }
    func stop() -> [Float] {
        isRunning = false
        defer { samples = [] }
        return samples
    }
}

final class PromptedTranscriber: DictationTranscriber {
    private(set) var waiting: [(String) -> Void] = []

    func transcribe(_ samples: [Float], words: [String], language: String, cancellation: Cancellation?,
                    completion: @escaping (String) -> Void) { waiting.append(completion) }
    func preview(_ samples: [Float], words: [String], language: String, finishedOnly: Bool, cancellation: Cancellation,
                 completion: @escaping (String?, TimeInterval) -> Void) {}
    func recordingEnded() {}
    func close() {}

    /// Danach läuft noch die Nachbearbeitung im Hintergrund.
    func finish(_ text: String) {
        waiting.removeFirst()(text)
        TextCleanup.queue.sync {}
        MainQueue.settle()
    }
}

/// Das Testmodell: schreibt um, was der Test ihm vorgibt.
struct TestModel: TextModel {
    struct Failure: Error {}
    var isReady = true
    var seconds = 0.0
    var change: @Sendable (_ text: String, _ instruction: String) throws -> String

    func rewrite(_ text: String, instruction: String) async throws -> String {
        if seconds > 0 { try await Task.sleep(for: .seconds(seconds)) }
        return try change(text, instruction)
    }
}

enum MainQueue {
    /// Alles, was schon für den Hauptthread ansteht, läuft.
    static func settle() {
        for _ in 0..<3 {
            var done = false
            DispatchQueue.main.async { done = true }
            while !done { RunLoop.main.run(until: .now + 0.005) }
        }
    }

    static func wait(upTo seconds: TimeInterval = 5, until condition: () -> Bool) {
        let deadline = Date.now.addingTimeInterval(seconds)
        while !condition(), Date.now < deadline { RunLoop.main.run(until: .now + 0.01) }
    }

    static func spin(_ seconds: TimeInterval) { RunLoop.main.run(until: .now + seconds) }
}
