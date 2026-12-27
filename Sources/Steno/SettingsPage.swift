import SwiftUI

struct SettingsPage: View {
    @ObservedObject var state: AppState
    @ObservedObject var models: ModelStore
    @ObservedObject private var history = HistoryStore.shared
    @State private var confirmClear = false
    @State private var confirmStopHistory = false
    @State private var meetingFolder = MeetingFolder.displayPath

    private static let project = URL(string: "https://github.com/Thesimpleex/steno")!
    private static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "–"

    var body: some View {
        PageScroll {
            PageHeader(title: L("Einstellungen"), subtitle: L("Alles bleibt auf diesem Mac."))

            TitledGroup(title: L("Diktieren")) {
                Row(title: L("Diktiersprache"), detail: languageNote) {
                    PillPicker(title: L("Diktiersprache"), selection: $state.language,
                               options: SpeechLanguage.allCases.map { ($0, "\($0.flag)  \($0.name)") })
                }
                RowDivider()
                HotKeyPicker(selection: $state.hotKey)
                RowDivider()
                toggle(L("Text automatisch einfügen"), L("Aus: Der Text landet nur in der Zwischenablage."), $state.autoInsert)
                RowDivider()
                PolishToggle()
                RowDivider()
                toggle(L("Musik beim Diktieren pausieren"), L("Spotify und Apple Music"), $state.pauseMusic)
                RowDivider()
                toggle(L("Töne beim Starten und Beenden"), nil, $state.sounds)
            }

            VoiceSettings(state: state)

            TitledGroup(title: L("Anzeige beim Diktieren")) {
                Button(L("Vorschau"), action: state.previewOverlay).buttonStyle(.pill)
            } content: {
                toggle(L("Text beim Sprechen mitlesen"), L("Was fest steht, ist kräftig; die letzten Wörter können sich noch ändern."), $state.liveText)
                RowDivider()
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 14) {
                        ForEach(OverlayStyle.allCases) { style in
                            OverlayTile(style: style, light: state.overlayTone.isLight, selected: state.overlayStyle == style) { state.overlayStyle = style }
                        }
                    }
                    Footnote(state.overlayStyle.detail)
                }
                .padding(.vertical, 16)
                RowDivider()
                Row(title: L("Aufnahmeanzeige")) {
                    PillPicker(title: L("Aufnahmeanzeige"), selection: $state.overlayTone, options: OverlayTone.allCases.map { ($0, $0.name) })
                }
            }

            TitledGroup(title: L("Sprachmodell")) {
                ForEach(ModelCatalog.all) { model in
                    modelRow(model)
                    RowDivider(inset: 28)
                }
                customModelRow
                RowDivider()
                Link(destination: ModelCatalog.browseURL) {
                    HStack(spacing: 5) {
                        Text(L("Alle Whisper-Modelle auf Hugging Face ansehen"))
                        Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .semibold)).accessibilityHidden(true)
                    }
                }
                .buttonStyle(.pill(.plain))
                .padding(.leading, -12)
                .padding(.top, 7)
            }

            TitledGroup(title: L("Verlauf")) {
                Row(title: L("Diktate aufbewahren")) {
                    PillPicker(title: L("Diktate aufbewahren"), selection: retention,
                               options: [0, 1, 7, 30].map { ($0, retentionLabel($0)) })
                }
                RowDivider()
                Row(title: L("Gespeichert: %lld", history.entries.count)) {
                    Button(L("Verlauf jetzt löschen"), role: .destructive) { confirmClear = true }
                        .buttonStyle(.pill(.destructive))
                        .disabled(history.entries.isEmpty)
                }
            }

            TitledGroup(title: L("Meetings")) {
                SpeakerSettings()
                RowDivider()
                Row(title: L("Speicherort"), detail: meetingFolder) {
                    Button(L("Ändern …")) {
                        if MeetingFolder.choose() { meetingFolder = MeetingFolder.displayPath }
                    }
                    .buttonStyle(.pill)
                    Button(L("Im Finder zeigen"), action: MeetingFolder.reveal).buttonStyle(.pill)
                }
                RowDivider()
                Footnote(L("Jedes Meeting liegt in einem eigenen Ordner mit Protokoll und Bildern. Der Ton wird nie gespeichert."))
                    .padding(.top, 12)
            }

            TitledGroup(title: L("Über Steno")) {
                toggle(L("Beim Anmelden öffnen"), nil, Binding(get: { state.autostart }, set: { state.setAutostart($0) }))
                RowDivider()
                toggle(L("Durchscheinend"), L("Der Schreibtisch schimmert durch Fenster und Aufnahmeanzeige."), $state.translucent)
                RowDivider()
                Row(title: L("Version %@", Self.version), detail: L("Freie Software unter der MIT-Lizenz.")) {
                    Link(destination: Self.project) {
                        HStack(spacing: 5) {
                            Text(L("Quellcode auf GitHub"))
                            Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .semibold)).accessibilityHidden(true)
                        }
                    }
                    .buttonStyle(.pill)
                }
            }
        }
        .confirmationDialog(L("Den ganzen Verlauf löschen?"), isPresented: $confirmClear) {
            Button(L("Löschen"), role: .destructive) { history.deleteAll() }
        } message: {
            Text(L("Das lässt sich nicht rückgängig machen."))
        }
        .confirmationDialog(L("Verlauf ausschalten?"), isPresented: $confirmStopHistory) {
            Button(L("Ausschalten und löschen"), role: .destructive) { history.retentionDays = 0 }
        } message: {
            Text(L("Die gespeicherten Diktate werden dabei gelöscht."))
        }
    }

    /// „Nicht speichern“ löscht den vorhandenen Verlauf – deshalb vorher nachfragen.
    private var retention: Binding<Int> {
        Binding(get: { history.retentionDays }, set: { days in
            if days == 0, !history.entries.isEmpty { confirmStopHistory = true } else { history.retentionDays = days }
        })
    }

    private func toggle(_ title: String, _ detail: String?, _ isOn: Binding<Bool>) -> some View {
        Row(title: title, detail: detail) {
            Toggle(title, isOn: isOn).toggleStyle(.ink)
        }
    }

    /// Wer Schweizerdeutsch wählt, soll das passende Modell finden, ohne danach zu suchen.
    private var languageNote: String? {
        guard models.active == ModelCatalog.recommended(for: .german).file, state.language != .automatic else { return state.language.note }
        return state.language == .swissGerman ? L("Dafür ist Whisper Large v3 Turbo genauer – unten bei „Sprachmodell“.")
            : L("Parakeet erkennt die Sprache selbst. Deine Wahl hilft bei sehr kurzen Antworten.")
    }

    // MARK: Modelle

    /// Das benutzte Modell trägt ein Häkchen. Keine Auswahlkreise: Wechseln geht über den Knopf rechts, und bei einem
    /// Modell, das noch fehlt, beginnt damit ein großer Download.
    private func modelRow(_ model: SpeechModel) -> some View {
        let selected = models.active == model.file
        let installed = models.installed.contains(model.file)
        return HStack(spacing: 8) {
            check(selected)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 7) {
                    Text(model.name).font(.rowTitle)
                    if model == ModelCatalog.recommended(for: state.language) {
                        Text(L("Empfohlen")).font(.detail).foregroundStyle(Theme.quiet)
                    }
                }
                Text("\(model.summary) · \(ByteCountFormatter.string(fromByteCount: model.bytes, countStyle: .file))")
                    .font(.detail).foregroundStyle(Theme.quiet)
                if case .failed(let failed, let reason) = models.download, failed == model {
                    Text(reason).font(.detail).foregroundStyle(Theme.accentText).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            modelActions(model, selected: selected, installed: installed)
        }
        .frame(minHeight: 32)
        .padding(.vertical, 9)
    }

    @ViewBuilder
    private func modelActions(_ model: SpeechModel, selected: Bool, installed: Bool) -> some View {
        switch models.download {
        case .loading(let m, let received) where m == model:
            ProgressView(value: Double(received), total: Double(model.bytes)).tint(Theme.ink).frame(width: 100)
            cancelButton
        case .checking(let m) where m == model:
            ProgressView().controlSize(.small)
            Text(L("Wird geprüft …")).font(.detail).foregroundStyle(Theme.quiet)
        case .failed(let m, _) where m == model:
            Button(L("Erneut versuchen")) { models.retryNow() }.buttonStyle(.pill)
            cancelButton
        default:
            if installed {
                if selected {
                    Text(L("In Benutzung")).font(.detail).foregroundStyle(Theme.quiet).padding(.trailing, 12)
                } else {
                    Button(L("Benutzen")) { models.select(model) }.buttonStyle(.pill)
                    IconButton(symbol: "trash", name: L("Löschen")) { models.delete(model) }
                }
            } else {
                Button(L("Laden und benutzen")) { models.select(model) }
                    .buttonStyle(.pill)
                    .disabled(models.isDownloading)
            }
        }
    }

    private var cancelButton: some View {
        IconButton(symbol: "xmark", name: L("Abbrechen")) { models.cancelDownload() }
    }

    private var customModelRow: some View {
        HStack(spacing: 8) {
            check(models.active?.hasPrefix("/") == true)
            VStack(alignment: .leading, spacing: 2) {
                Text(L("Eigenes Modell")).font(.rowTitle)
                Text(models.customPath ?? L("Eine ggml-Datei von whisper.cpp, z. B. von Hugging Face."))
                    .font(.detail).foregroundStyle(Theme.quiet).lineLimit(1).truncationMode(.middle)
                if let problem = models.problem {
                    Text(problem).font(.detail).foregroundStyle(Theme.accentText)
                }
            }
            Spacer(minLength: 12)
            Button(L("Datei wählen …")) { models.chooseCustomFile() }.buttonStyle(.pill)
        }
        .frame(minHeight: 32)
        .padding(.vertical, 9)
    }

    private func check(_ selected: Bool) -> some View {
        Image(systemName: "checkmark")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Theme.ink)
            .opacity(selected ? 1 : 0)
            .frame(width: 20, alignment: .leading)
            .accessibilityHidden(true)
    }
}

/// Auswahlkachel mit kleiner Bildschirm-Skizze.
private struct OverlayTile: View {
    let style: OverlayStyle
    let light: Bool
    let selected: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        let frame = RoundedRectangle(cornerRadius: 11, style: .continuous)
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                ScreenSketch(style: style, light: light)
                    .frame(height: 84)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .padding(3)
                    .overlay(frame.strokeBorder(selected ? Theme.ink : hovering ? Theme.track : Theme.hairline, lineWidth: selected ? 2 : 1))
                HStack(spacing: 5) {
                    Text(style.name)
                        .font(.system(size: 13, weight: selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Theme.ink : Theme.quiet)
                    if selected { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.ink) }
                }
            }
            .contentShape(Rectangle())
            .contentShape(.focusEffect, frame)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(style.name)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .frame(maxWidth: .infinity)
    }
}

/// Angedeuteter Bildschirm: Menüleiste, Dock und die Anzeige an der Notch oder als Blase.
private struct ScreenSketch: View {
    let style: OverlayStyle
    let light: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        ZStack {
            LinearGradient(colors: dark ? [Color(red: 0.36, green: 0.35, blue: 0.335), Color(red: 0.27, green: 0.26, blue: 0.25)]
                                        : [Color(red: 0.80, green: 0.78, blue: 0.75), Color(red: 0.66, green: 0.64, blue: 0.61)],
                           startPoint: .top, endPoint: .bottom)
            VStack(spacing: 0) {
                Rectangle().fill(.white.opacity(dark ? 0.16 : 0.5)).frame(height: 7)
                Spacer()
                RoundedRectangle(cornerRadius: 3, style: .continuous).fill(.white.opacity(dark ? 0.16 : 0.45)).frame(width: 64, height: 9)
                    .padding(.bottom, 4)
            }
            VStack(spacing: 0) {
                if style != .bubble {
                    // Hell schwebt sie unter der Kamera, dunkel wächst sie aus ihr heraus.
                    camera(width: light ? 26 : 50, height: light ? 7 : 11)
                    if light { pill.padding(.top, 3) }
                }
                Spacer()
                if style != .notch {
                    pill
                        .opacity(style == .automatic ? 0.45 : 1)
                        .padding(.bottom, 17)
                }
            }
        }
    }

    private func camera(width: CGFloat, height: CGFloat) -> some View {
        UnevenRoundedRectangle(bottomLeadingRadius: 4, bottomTrailingRadius: 4, style: .continuous).fill(.black)
            .frame(width: width, height: height)
            .overlay(alignment: .leading) { if !light { dot } }
    }

    private var pill: some View {
        Capsule().fill(light ? Color(white: 0.98) : .black).frame(width: 38, height: 11).overlay(alignment: .leading) { dot }
            .shadow(color: .black.opacity(light ? 0.18 : 0), radius: 2, y: 1)
    }

    private var dot: some View { Circle().fill(Theme.accent).frame(width: 4, height: 4).padding(.leading, 6) }
}
