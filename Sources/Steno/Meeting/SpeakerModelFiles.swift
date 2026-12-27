import Foundation

/// NVIDIA Nemotron 3 Diarization als Core-ML-Fassung von Fluid Inference, aus einem öffentlichen Ordner auf Hugging Face.
enum SpeakerModelFiles {
    struct File: Equatable {
        /// Pfad im eigenen Ordner.
        let path: String
        let bytes: Int64
        let sha256: String
        /// Pfad im Ordner auf Hugging Face.
        let source: String
    }

    static let model = "Nemotron3Diarizer_fast128.mlmodelc"
    static let silence = "learnable_sil_emb.bin"
    /// Feste Revision, zu der die Prüfsummen gehören – ein späterer Austausch auf „main“ ändert nichts.
    static let revision = "25a90f97f254428d4b30374b76af9c74fdee8327"
    static let base = URL(string: "https://huggingface.co/FluidInference/nemotron-3-diarization-coreml/resolve/\(revision)")!
    static let all = [
        file(silence, 2_048, "d4417b3c0eabdf7c47032fac2b5b5a7ee83d819a6ddda8fd8eaf74e2b5cc4ac7", source: silence),
        file("\(model)/analytics/coremldata.bin", 243, "a71e06616a3ae7bddef06ce5dfc7fe523a286e489f63a8da2fc4f1e940d560a4"),
        file("\(model)/coremldata.bin", 758, "ebcca7245d8d774305752b9f2b79433ad1858f8a06df3b326e0ae6305d981d25"),
        file("\(model)/model.mil", 502_794, "e7c029a46d9f327bec4c47fc34e5d32ee2cec9ce596950af0c403d05146b4ead"),
        file("\(model)/weights/weight.bin", 198_590_592, "e8c90d2d0e16787a420de6805fd5b7a95c116fac0163208b5bc4d8a9ae459ca4"),
    ]
    static let bytes = all.reduce(0) { $0 + $1.bytes }

    private static func file(_ path: String, _ bytes: Int64, _ sha256: String, source: String? = nil) -> File {
        File(path: path, bytes: bytes, sha256: sha256, source: source ?? "monolithic/v2/\(path)")
    }
}
