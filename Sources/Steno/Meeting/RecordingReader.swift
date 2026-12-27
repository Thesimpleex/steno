import AVFoundation

/// Liest den Ton einer Audio- oder Videodatei Stück für Stück, schon im Whisper-Format: 16 kHz, mono, Float32.
/// So liegt auch von einer stundenlangen Aufnahme nie mehr als ein kurzer Abschnitt im Speicher.
final class RecordingReader {
    /// Sekunden.
    let duration: TimeInterval
    /// Wann aufgenommen wurde: laut Datei, sonst das Datum der Datei selbst.
    let recordedAt: Date

    private let reader: AVAssetReader
    private let output: AVAssetReaderAudioMixOutput

    init(_ url: URL) async throws {
        do {
            let asset = AVURLAsset(url: url)
            let tracks = try await asset.loadTracks(withMediaType: .audio)
            guard !tracks.isEmpty else { throw RecordingError.noSound }
            let length = try await asset.load(.duration).seconds
            duration = length.isFinite ? max(0, length) : 0
            let created = try? await asset.load(.creationDate)?.load(.dateValue)
            recordedAt = created ?? Self.fileDate(url)
            reader = try AVAssetReader(asset: asset)
            // Teams und OBS legen jede Stimme gern auf eine eigene Spur – hier kommen alle zusammen.
            output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: Chunker.sampleRate, AVNumberOfChannelsKey: 1,
                AVLinearPCMIsFloatKey: true, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsNonInterleaved: false,
                AVLinearPCMIsBigEndianKey: false,
            ])
            guard reader.canAdd(output) else { throw RecordingError.unreadable }
            reader.add(output)
            guard reader.startReading() else { throw RecordingError.unreadable }
        } catch let error as RecordingError {
            throw error
        } catch {
            throw RecordingError.unreadable  // was AVFoundation dazu sagt („-11800“), hilft niemandem
        }
    }

    deinit { reader.cancelReading() }

    /// Das nächste Stück, nil am Ende der Datei.
    func next() throws -> [Float]? {
        guard let buffer = output.copyNextSampleBuffer() else {
            guard reader.status == .completed else { throw RecordingError.unreadable }
            return nil
        }
        guard let block = CMSampleBufferGetDataBuffer(buffer) else { return [] }
        let bytes = CMBlockBufferGetDataLength(block)
        var samples = [Float](repeating: 0, count: bytes / MemoryLayout<Float>.size)
        let status = samples.withUnsafeMutableBytes {
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!)
        }
        guard status == kCMBlockBufferNoErr else { throw RecordingError.unreadable }
        return samples
    }

    /// Kopieren und Herunterladen setzen das Erstellungsdatum oft neu, das Änderungsdatum bleibt – das ältere stimmt eher.
    private static func fileDate(_ url: URL) -> Date {
        let values = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
        return [values?.creationDate, values?.contentModificationDate].compactMap { $0 }.min() ?? .now
    }
}

enum RecordingError: LocalizedError, Equatable {
    case unreadable, noSound, noSpeech

    var errorDescription: String? {
        switch self {
        case .unreadable: return L("Diese Datei lässt sich nicht lesen.")
        case .noSound: return L("Diese Datei enthält keinen Ton.")
        case .noSpeech: return L("Hier war keine Sprache zu hören.")
        }
    }
}
