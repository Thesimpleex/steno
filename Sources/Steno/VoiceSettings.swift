import SwiftUI

extension Settings {
    /// „Neuer Absatz“, „streich das“ und die anderen Diktierbefehle ausführen.
    static var dictationCommands: Bool {
        get { UserDefaults.standard.object(forKey: "diktierBefehle") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "diktierBefehle") }
    }
}

/// Was sich in den Einstellungen unter „Bearbeiten per Stimme“ wählen lässt.
final class VoiceOptions: ObservableObject {
    static let shared = VoiceOptions()

    @Published var commands = Settings.dictationCommands { didSet { Settings.dictationCommands = commands } }
    /// Die gewählte Taste zum Ändern von Text; nil: ausgeschaltet.
    @Published var chosenKey: HotKey? {
        didSet {
            UserDefaults.standard.set(chosenKey?.rawValue ?? Self.off, forKey: Self.key)
            onKeyChanged()
        }
    }
    var onKeyChanged: () -> Void = {}

    private static let key = "aenderTaste"
    private static let off = "aus"

    private init() {
        let stored = UserDefaults.standard.string(forKey: Self.key)
        chosenKey = stored == Self.off ? nil : stored.flatMap(HotKey.init(rawValue:)) ?? .rightOption
    }

    func editKey(besides dictationKey: HotKey) -> HotKey? { Self.editKey(chosenKey, besides: dictationKey) }

    /// Eine Taste kann nur eins von beidem. Wird mit ihr schon diktiert, weicht das Ändern auf eine andere aus.
    static func editKey(_ chosen: HotKey?, besides dictationKey: HotKey) -> HotKey? {
        guard chosen == dictationKey else { return chosen }
        return dictationKey == .rightOption ? .rightCommand : .rightOption
    }
}

/// Diktierbefehle samt Übersicht, und die Taste zum Ändern von markiertem Text.
struct VoiceSettings: View {
    @ObservedObject var state: AppState
    @ObservedObject private var options = VoiceOptions.shared

    var body: some View {
        TitledGroup(title: L("Bearbeiten per Stimme")) {
            Row(title: L("Diktierbefehle"),
                detail: L("Mach vor und nach dem Befehl eine kurze Pause. Mitten im Satz gesprochen bleibt er Text.")) {
                Toggle(L("Diktierbefehle"), isOn: $options.commands).toggleStyle(.ink)
            }
            if options.commands {
                CommandList(language: state.language).padding(.bottom, 12)
            }
            RowDivider()
            Row(title: L("Markierten Text ändern"),
                detail: L("Text markieren, Taste halten und sagen, was passieren soll, zum Beispiel „mach das kürzer“. ⌘Z nimmt es zurück.")) {
                PillPicker(title: L("Markierten Text ändern"), selection: editKey, options: keys)
            }
        }
    }

    private var editKey: Binding<HotKey?> {
        Binding(get: { options.editKey(besides: state.hotKey) }, set: { options.chosenKey = $0 })
    }

    /// Die Diktier-Taste steht nicht zur Wahl.
    private var keys: [(value: HotKey?, label: String)] {
        [(nil, L("Aus"))] + HotKey.allCases.filter { $0 != state.hotKey }.map { ($0, $0.name) }
    }
}

/// Was man sagen kann, in der eingestellten Diktiersprache.
private struct CommandList: View {
    let language: SpeechLanguage

    private var commands: [(wording: String, effect: String)] {
        let code = language == .automatic ? Localization.bundle.preferredLocalizations.first ?? "de" : language.whisperCode
        return (DictationCommands.phrases[code] ?? DictationCommands.phrases["en"] ?? []).compactMap { kind, wording in
            guard let first = wording.first, let effect = effect(of: kind) else { return nil }
            return (first, effect)
        }
    }

    private func effect(of kind: DictationCommands.Kind) -> String? {
        switch kind {
        case .paragraph: return L("Neuer Absatz mit Leerzeile")
        case .line: return L("Weiter in der nächsten Zeile")
        case .bullet: return L("Neuer Punkt einer Aufzählung")
        case .nextBullet: return nil  // gilt nur, wenn schon eine Aufzählung läuft
        case .deleteThat: return L("Löscht den Satz davor. Allein gesprochen löscht es das letzte Diktat.")
        case .deleteSentence: return L("Löscht den Satz davor, auch im letzten Diktat")
        }
    }

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 20, verticalSpacing: 7) {
            ForEach(commands, id: \.wording) { command in
                GridRow {
                    Text(command.wording).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.ink)
                    Text(command.effect).font(.detail).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
