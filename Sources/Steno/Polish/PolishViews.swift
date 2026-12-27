import SwiftUI

/// Der Schalter in den Einstellungen.
struct PolishToggle: View {
    @AppStorage(Settings.polishKey) private var isOn = false
    @ObservedObject private var history = HistoryStore.shared

    var body: some View {
        Row(title: L("Text glätten"), detail: detail) {
            Toggle(L("Text glätten"), isOn: $isOn).toggleStyle(.ink)
        }
    }

    private var detail: String {
        guard let model = TextModels.shared else {
            return L("Ohne „ähm“ und Gestotter, Mails mit Leerzeilen. Füllwörter und Versprecher brauchen Apple Intelligence (ab macOS 26).")
        }
        // Ohne Verlauf bleibt nur das Original des letzten Diktats, über das Menü.
        return model.isReady
            ? history.retentionDays == 0 ? L("Ohne „ähm“, Füllwörter und Versprecher, Mails mit Leerzeilen. Das Original des letzten Diktats steht im Menü.")
                : L("Ohne „ähm“, Füllwörter und Versprecher, Mails mit Leerzeilen. Das Original steht im Verlauf.")
            : L("Ohne „ähm“ und Gestotter, Mails mit Leerzeilen. Für Füllwörter und Versprecher Apple Intelligence in den Systemeinstellungen einschalten.")
    }
}

/// Der Text eines Diktats im Verlauf. War er geglättet, lässt sich darunter ansehen, wie er gesagt wurde.
struct PolishedText: View {
    let entry: HistoryEntry
    @State private var showsOriginal = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(entry.text).textSelection(.enabled)
            if let original = entry.original {
                if showsOriginal {
                    Text(original).textSelection(.enabled).foregroundStyle(Theme.quiet)
                }
                HStack(spacing: 14) {
                    link(showsOriginal ? L("Original ausblenden") : L("Original anzeigen")) { showsOriginal.toggle() }
                    if showsOriginal { link(L("Original kopieren")) { TextInsertion.copy(original) } }
                }
            }
        }
    }

    private func link(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(.plain).font(.detail).foregroundStyle(Theme.quiet)
    }
}
