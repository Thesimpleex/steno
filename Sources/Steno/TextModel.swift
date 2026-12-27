import Foundation

/// Ein Sprachmodell, das nur auf diesem Mac läuft.
protocol TextModel: Sendable {
    var isReady: Bool { get }
    /// Formt `text` nach `instruction` um und gibt nur den neuen Text zurück.
    func rewrite(_ text: String, instruction: String) async throws -> String
}
