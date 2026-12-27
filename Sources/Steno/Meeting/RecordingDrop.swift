import AppKit
import SwiftUI

extension RecordingImport {
    /// Fragt nach Aufnahmen und stellt sie an – für die Meetings-Seite und das Menü.
    func choose() {
        let panel = NSOpenPanel()
        panel.message = L("Audio oder Video wählen – Steno schreibt daraus ein Protokoll mit Zeitstempeln.")
        panel.prompt = L("Umwandeln")
        panel.allowedContentTypes = Self.types
        panel.allowsMultipleSelection = true
        NSApp.activate()
        if panel.runModal() == .OK { add(panel.urls) }
    }

    /// Abgelegte Dateien, in ihrer Reihenfolge.
    func add(_ dropped: [NSItemProvider]) {
        Task { @MainActor in
            var files: [URL] = []
            for provider in dropped {
                let file = await withCheckedContinuation { done in
                    _ = provider.loadObject(ofClass: URL.self) { url, _ in done.resume(returning: url) }
                }
                if let file, file.isFileURL { files.append(file) }
            }
            add(files)
        }
    }
}

extension RecordingImport.Progress {
    /// „42 %“, so geschrieben wie in der Sprache des Macs üblich.
    var percentText: String { (Double(percent) / 100).formatted(.percent.precision(.fractionLength(0))) }
}

extension RecordingImport.Outcome {
    /// Das fertige Protokoll, solange es noch in der Ablage liegt.
    var transcript: MeetingLibrary.Item? {
        guard case .success(let item) = result, FileManager.default.fileExists(atPath: item.folder.path) else { return nil }
        return item
    }

    /// Warum es kein Protokoll gibt, und wenn möglich, was hilft.
    var failure: String? {
        guard case .failure(let error) = result else { return nil }
        if error as? RecordingError == .unreadable {
            return L("Diese Datei lässt sich nicht lesen. Steno öffnet alles, was der QuickTime Player abspielt, etwa m4a, mp3, wav, mp4 und mov.")
        }
        return error.localizedDescription
    }
}

/// Hierher zieht man Aufnahmen; angenommen werden sie auf der ganzen Seite. `targeted`: Gerade hält jemand Dateien darüber.
struct RecordingDropArea: View {
    let targeted: Bool
    let choose: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        HStack(spacing: 14) {
            Image(systemName: "waveform")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(targeted ? Theme.ink : Theme.quiet)
                .frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(targeted ? L("Loslassen zum Umwandeln") : L("Aufnahme hierher ziehen")).font(.rowTitle).foregroundStyle(Theme.ink)
                Text(L("Aus Audio- und Videodateien wird ein Protokoll mit Zeitstempeln.")).font(.detail).foregroundStyle(Theme.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Button(L("Auswählen …"), action: choose).buttonStyle(.pill).fixedSize()
        }
        .padding(.leading, 16)
        .padding(.trailing, 14)
        .padding(.vertical, 13)
        .background(targeted ? Theme.well : .clear, in: shape)
        .overlay { shape.strokeBorder(targeted ? Theme.focus : Theme.track, style: StrokeStyle(lineWidth: 1, dash: targeted ? [] : [4, 4])) }
        .animation(.easeOut(duration: 0.12), value: targeted)
    }
}

/// Eine Zeile je Datei. Oben steht, was gerade läuft, dann die Wartenden, darunter die Ergebnisse, das neueste zuerst –
/// so bleibt der Fortschritt auch nach vielen fertigen Dateien im Bild.
/// Eigene Ansicht, damit der Fortschritt nur sie neu zeichnet und nicht die ganze Seite.
struct RecordingList: View {
    @ObservedObject var recordings: RecordingImport
    let open: (MeetingLibrary.Item) -> Void
    /// So viele Wartende stehen einzeln da; bei einem ganzen Ordner voller Aufnahmen bliebe sonst kein Platz für die Meetings.
    private static let shownWaiting = 4

    var body: some View {
        // Wer ein Protokoll in den Papierkorb gelegt hat, will es hier nicht mehr sehen.
        let outcomes = recordings.outcomes.filter { $0.transcript != nil || $0.failure != nil }
        if recordings.progress != nil || !outcomes.isEmpty {
            TitledGroup(title: L("Importierte Aufnahmen")) {
                if recordings.progress == nil {
                    Button(L("Ausblenden"), action: recordings.clearOutcomes).buttonStyle(.pill(.plain)).padding(.trailing, -12)
                } else if !recordings.waiting.isEmpty {
                    Button(L("Alle abbrechen")) { recordings.cancel() }.buttonStyle(.pill(.plain)).padding(.trailing, -12)
                }
            } content: {
                if let progress = recordings.progress {
                    active(progress)
                    RowDivider()
                }
                ForEach(recordings.waiting.prefix(Self.shownWaiting), id: \.self) { file in
                    let name = file.deletingPathExtension().lastPathComponent
                    RecordingRow(name: name, detail: L("Wartet")) { cancelButton(name, file) }
                    RowDivider()
                }
                if recordings.waiting.count > Self.shownWaiting {
                    Footnote(L("Weitere in der Warteschlange: %lld", recordings.waiting.count - Self.shownWaiting)).padding(.vertical, 11)
                    RowDivider()
                }
                ForEach(outcomes.reversed()) { outcome in
                    row(outcome)
                    RowDivider()
                }
            }
        }
    }

    @ViewBuilder private func row(_ outcome: RecordingImport.Outcome) -> some View {
        if let item = outcome.transcript {
            MeetingRow(info: item.info, detail: outcome.incomplete ? L("Protokoll unvollständig: Der Rest der Datei war nicht lesbar.")
                       : L("Protokoll fertig"), warns: outcome.incomplete) { open(item) }
        } else if let failure = outcome.failure {
            RecordingRow(name: outcome.name, detail: failure, failed: true) { EmptyView() }
        }
    }

    private func active(_ progress: RecordingImport.Progress) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            RecordingRow(name: progress.name, detail: progress.waitsForModel ? L("Wartet auf das Sprachmodell")
                         : L("Wird umgewandelt · %@", progress.percentText)) {
                if let file = recordings.current { cancelButton(progress.name, file) }
            }
            // Ein leerer Balken sähe über der Trennlinie wie eine zweite aus.
            if !progress.waitsForModel || progress.fraction > 0 {
                FineProgress(fraction: progress.fraction, name: progress.name).padding(.bottom, 13)
            }
        }
    }

    private func cancelButton(_ name: String, _ file: URL) -> some View {
        IconButton(symbol: "xmark", name: L("Abbrechen: %@", name)) { recordings.cancel(file) }.padding(.trailing, -7)
    }
}

/// Feiner Balken in Tinte. Der vom System wird grau, sobald man in einer anderen App weiterarbeitet – genau dann läuft er meist.
private struct FineProgress: View {
    let fraction: Double
    let name: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Capsule().fill(Theme.well)
            .overlay {
                Capsule().fill(Theme.ink)
                    .scaleEffect(x: min(1, max(0, fraction)), anchor: .leading)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: fraction)
            }
            .clipShape(Capsule())
            .frame(height: 3)
            .accessibilityRepresentation { ProgressView(value: fraction).accessibilityLabel(name) }
    }
}

private struct RecordingRow<Trailing: View>: View {
    let name: String
    let detail: String
    var failed = false
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(name).font(.rowTitle).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle).help(name)
                Text(detail).font(.time).foregroundStyle(failed ? Theme.accentText : Theme.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 12)
            trailing
        }
        .padding(.vertical, 11)
    }
}
