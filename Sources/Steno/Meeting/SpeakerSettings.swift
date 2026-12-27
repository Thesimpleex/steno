import SwiftUI

/// Der Schalter „Personen unterscheiden“ mit dem Modell, das er braucht. Kommt ohne Zustand von außen aus und passt so
/// in jede Liste von Einstellungen.
struct SpeakerSettings: View {
    @ObservedObject var store = SpeakerModelStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Row(title: L("Personen unterscheiden"), detail: detail) {
                status
                Toggle(L("Personen unterscheiden"), isOn: Binding(get: { store.isOn }, set: store.turn(on:))).toggleStyle(.ink)
            }
            if case .failed(let reason) = store.state {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(reason).font(.detail).foregroundStyle(Theme.accentText).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 12)
                    Button(L("Erneut versuchen"), action: store.load).buttonStyle(.pill)
                }
                .padding(.bottom, 9)
            }
        }
        .onAppear(perform: store.resume)
    }

    private var detail: String {
        let text = L("Im Ton des Macs und in Aufnahmen bekommt jede Stimme einen eigenen Namen. Stimmprofile werden nicht gespeichert.")
        guard store.state != .ready else { return text }
        return text + " " + L("Dafür lädt Steno einmalig ein Modell (%@).", ByteCountFormatter.string(fromByteCount: SpeakerModelFiles.bytes, countStyle: .file))
    }

    @ViewBuilder private var status: some View {
        switch store.state {
        case .loading(let received):
            ProgressView(value: Double(received), total: Double(SpeakerModelFiles.bytes)).tint(Theme.ink).frame(width: 100)
        case .checking:
            ProgressView().controlSize(.small)
            Text(L("Wird geprüft …")).font(.detail).foregroundStyle(Theme.quiet)
        case .ready where !store.isOn:
            IconButton(symbol: "trash", name: L("Modell löschen"), action: store.delete)
        case .missing, .ready, .failed:
            EmptyView()
        }
    }
}
