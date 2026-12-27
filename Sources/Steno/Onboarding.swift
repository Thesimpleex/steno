import AppKit
import SwiftUI

/// Einrichtungs-Assistent beim ersten Start: Sprache wählen, Modell laden, Freigaben erteilen, ausprobieren.
final class Onboarding: NSObject, NSWindowDelegate {
    static var completed: Bool {
        get { UserDefaults.standard.bool(forKey: "einrichtungFertig") }
        set { UserDefaults.standard.set(newValue, forKey: "einrichtungFertig") }
    }

    private var window: NSWindow?
    private let state: AppState
    private let models: ModelStore

    init(state: AppState, models: ModelStore) {
        self.state = state
        self.models = models
    }

    func show() {
        if window == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 600),
                                  styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            window.title = L("Steno einrichten")
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isMovableByWindowBackground = true
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.contentView = NSHostingView(rootView: OnboardingView(state: state, models: models) { [weak self] autostart in
                Onboarding.completed = true
                self?.state.setAutostart(autostart)
                self?.window?.close()
            })
            window.center()
            self.window = window
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        hideDockIconIfLastWindow(closing: notification.object as? NSWindow)
    }
}

/// Dock-Symbol nur ausblenden, wenn kein anderes Steno-Fenster mehr offen ist.
func hideDockIconIfLastWindow(closing: NSWindow?) {
    DispatchQueue.main.async {
        let otherOpen = NSApp.windows.contains { $0 !== closing && $0.isVisible && $0.styleMask.contains(.titled) }
        if !otherOpen { NSApp.setActivationPolicy(.accessory) }
    }
}

enum Step: Int, CaseIterable {
    case welcome, language, microphone, accessibility, model, practice, done
}

struct OnboardingView: View {
    @ObservedObject var state: AppState
    @ObservedObject var models: ModelStore
    let finish: (_ autostart: Bool) -> Void
    @State var step = Step.welcome
    @State var practice = ""
    @FocusState private var practiceFocused: Bool
    @State var autostart = true
    /// macOS zeigt seinen Hinweis nur beim ersten Mal; danach führt der Knopf direkt in die Systemeinstellungen.
    @State var askedForAccessibility = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            Stage(step: step, state: state, models: models, spoken: practice)
            Group {
                switch step {
                case .welcome: welcome
                case .language: language
                case .model: model
                case .microphone: microphone
                case .accessibility: accessibility
                case .practice: practiceStep
                case .done: done
                }
            }
            .frame(width: Self.column, alignment: .leading)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.top, 26)
            .transition(reduceMotion ? .opacity
                        : .asymmetric(insertion: .offset(x: 24).combined(with: .opacity), removal: .opacity))
            .id(step)

            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.page)
        .ignoresSafeArea()  // das schwarze Band reicht bis unter die Titelleiste
        .frame(width: 620, height: 600)
        .animation(.easeOut(duration: 0.22), value: step)
    }

    private static let column: CGFloat = 460

    // MARK: Schritte

    private var welcome: some View {
        stepLayout(L("Sprechen statt tippen"),
                   L("Taste halten, sprechen, loslassen – dein Text erscheint dort, wo der Cursor steht. In jeder App.")) {
            VStack(alignment: .leading, spacing: 0) {
                point(L("Privat"), L("Deine Stimme und deine Texte bleiben auf deinem Mac."))
                point(L("Schnell"), L("Ein Satz ist in unter einer Sekunde fertig."))
                point(L("Kostenlos"), L("Open Source, ohne Konto und Abo."))
            }
        }
    }

    private var language: some View {
        stepLayout(L("Welche Sprache sprichst du?"),
                   L("Lässt sich jederzeit in der Menüleiste ändern.")) {
            VStack(alignment: .leading, spacing: 8) {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
                    ForEach(SpeechLanguage.allCases.filter { $0 != .automatic }) { languageButton($0) }
                }
                languageButton(.automatic)
                if let note = state.language.note { Footnote(note).padding(.top, 2) }
            }
        }
    }

    private func languageButton(_ option: SpeechLanguage) -> some View {
        let selected = state.language == option
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return Button { state.language = option } label: {
            HStack(spacing: 10) {
                Text(option.flag).font(.system(size: 16))
                Text(option.name).font(.system(size: 13, weight: selected ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                if selected { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)) }
            }
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 13)
            .frame(height: 38)
            .overlay(shape.strokeBorder(selected ? Theme.ink : Theme.hairline, lineWidth: selected ? 1.5 : 1))
            .contentShape(shape)
            .contentShape(.focusEffect, shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var downloading: SpeechModel {
        switch models.download {
        case .loading(let model, _), .checking(let model), .failed(let model, _): return model
        case .idle: return ModelCatalog.recommended()
        }
    }

    private var model: some View {
        let ready = models.active != nil && !models.isDownloading
        return stepLayout(ready ? L("Sprachmodell geladen") : L("Sprachmodell laden"),
                   ready ? L("Das Sprachmodell liegt auf deinem Mac. Steno arbeitet ab jetzt komplett offline.")
                         : L("Einmaliger Download von Hugging Face (%@). Danach arbeitet Steno komplett offline. Du kannst schon weitermachen – der Download läuft im Hintergrund.", size(downloading.bytes))) {
            VStack(alignment: .leading, spacing: 16) {
                if ready {
                    success(L("Bereit"))
                } else if models.hasAnyModel && !models.isDownloading && models.problem == nil {
                    waiting(L("Wird geladen …"))
                } else {
                    switch models.download {
                    case .failed(let model, let reason):
                        VStack(alignment: .leading, spacing: 12) {
                            problem(reason)
                            HStack(spacing: 8) {
                                Button(L("Erneut versuchen")) { models.retryNow() }.buttonStyle(.pill(.primary))
                                if model.space > ModelCatalog.compact.space {
                                    Button(L("Kleineres Modell laden (%@)", size(ModelCatalog.compact.bytes))) { models.select(ModelCatalog.compact) }
                                        .buttonStyle(.pill)
                                }
                            }
                        }
                    case .checking:
                        waiting(L("Wird geprüft …"))
                    case .loading(let model, let received):
                        VStack(alignment: .leading, spacing: 8) {
                            ProgressView(value: Double(received), total: Double(model.bytes)).tint(Theme.ink)
                            Text(L("%@ von %@", size(received), size(model.bytes))).font(.time).foregroundStyle(Theme.quiet)
                        }
                    case .idle:
                        if let text = models.problem { problem(text) }
                        Button(L("Herunterladen")) { models.select(ModelCatalog.recommended()) }
                            .buttonStyle(.pill(.primary, large: true))
                    }
                }
                Footnote(L("Andere Modelle findest du später in den Einstellungen."))
            }
            .onAppear { models.prepare() }
        }
    }

    private var microphone: some View {
        stepLayout(L("Mikrofon erlauben"),
                   state.microphoneDenied ? L("Steno hört nur zu, solange du diktierst oder ein Meeting läuft. Der Zugriff wurde abgelehnt – du kannst ihn in den Systemeinstellungen erlauben.")
                                          : L("Steno hört nur zu, solange du diktierst oder ein Meeting läuft. Klicke unten und bestätige mit „Erlauben“.")) {
            if state.microphone {
                success(L("Mikrofon ist erlaubt"))
            } else if state.microphoneDenied {
                VStack(alignment: .leading, spacing: 14) {
                    Button(L("Systemeinstellungen öffnen"), action: state.requestMicrophone).buttonStyle(.pill(.primary, large: true))
                    Footnote(L("Systemeinstellungen › Datenschutz & Sicherheit › Mikrofon: den Schalter neben „Steno“ einschalten."))
                    switchPicture
                }
            } else {
                Button(L("Zugriff erlauben …"), action: state.requestMicrophone).buttonStyle(.pill(.primary, large: true))
            }
        }
    }

    private var accessibility: some View {
        stepLayout(L("Bedienungshilfen erlauben"),
                   L("Damit Steno die Diktier-Taste erkennt und Text am Cursor einfügen kann, braucht es die Freigabe „Bedienungshilfen“. Tastendrücke werden nie gespeichert.")) {
            if state.accessibility {
                success(L("Erlaubt – alles bereit"))
            } else {
                VStack(alignment: .leading, spacing: 18) {
                    Button(askedForAccessibility ? L("Systemeinstellungen öffnen") : L("Zugriff erlauben …")) {
                        state.requestAccessibility()
                        askedForAccessibility = true
                    }
                    .buttonStyle(.pill(.primary, large: true))
                    VStack(alignment: .leading, spacing: 8) {
                        instruction(1, askedForAccessibility ? L("Im Hinweis von macOS „Systemeinstellungen öffnen“ wählen. Kein Hinweis zu sehen? Dann oben klicken.")
                                    : L("Im Hinweis von macOS „Systemeinstellungen öffnen“ wählen."))
                        instruction(2, L("Den Schalter neben „Steno“ einschalten."))
                        instruction(3, L("Falls gefragt, mit dem Mac-Passwort bestätigen – dann hierher zurückkehren."))
                    }
                    switchPicture
                }
            }
        }
    }

    private var practiceStep: some View {
        let spoken = !practice.trimmingCharacters(in: .whitespaces).isEmpty
        return stepLayout(L("Jetzt ausprobieren"),
                          L("Klicke in das Feld, halte %@ (%@), sprich einen Satz und lass los.",
                            state.hotKey.symbol, state.hotKey.location)) {
            VStack(alignment: .leading, spacing: 12) {
                let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
                TextField(L("Hier erscheint dein Text …"), text: $practice, prompt: Text(""), axis: .vertical)
                    .lineLimit(2...3)
                    .textFieldStyle(.plain)
                    .placeholder(L("Hier erscheint dein Text …"), when: practice.isEmpty)
                    .accessibilityLabel(L("Hier erscheint dein Text …"))
                    .font(.system(size: 17, design: .serif))
                    .foregroundStyle(Theme.ink)
                    .focused($practiceFocused)
                    .padding(13)
                    .frame(maxWidth: .infinity, minHeight: 76, alignment: .topLeading)
                    .background(Theme.well, in: shape)
                    .overlay(shape.strokeBorder(practiceFocused ? Theme.focus : .clear, lineWidth: 1))
                    .onAppear { practiceFocused = true }
                if spoken {
                    success(L("Funktioniert."))
                } else if !state.modelReady {
                    waiting(L("Das Sprachmodell lädt noch. Du kannst warten oder diesen Schritt überspringen."))
                }
                HotKeyPicker(selection: $state.hotKey, compact: true)
            }
        }
    }

    private var done: some View {
        stepLayout(L("Alles bereit"), L("Steno läuft jetzt in der Menüleiste und funktioniert in jeder App.")) {
            VStack(alignment: .leading, spacing: 0) {
                tip([state.hotKey.symbol], L("halten, sprechen, loslassen"))
                tip([state.hotKey.symbol, state.hotKey.symbol], L("zweimal tippen zum freihändigen Diktieren, einmal zum Beenden"))
                tip(["esc"], L("bricht ab – innerhalb von 3 s erneut drücken, um fortzusetzen"))
                tip(["⌃", "⌥", "V"], L("fügt das letzte Diktat erneut ein"))
                Row(title: L("Steno beim Anmelden öffnen")) {
                    Toggle(L("Steno beim Anmelden öffnen"), isOn: $autostart).toggleStyle(.ink)
                }
            }
        }
    }

    // MARK: Fußzeile

    private var footer: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                ForEach(Step.allCases, id: \.self) { s in
                    Capsule().fill(s == step ? Theme.ink : Theme.track)
                        .frame(width: s == step ? 18 : 6, height: 6)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L("%lld von %lld", step.rawValue + 1, Step.allCases.count))
            Spacer()
            if step != .welcome, step != .done {
                Button(L("Zurück")) { step = Step(rawValue: step.rawValue - 1) ?? .welcome }
                    .buttonStyle(.pill(.secondary, large: true))
            }
            Button(nextTitle) {
                if step == .done { finish(autostart) } else { step = Step(rawValue: step.rawValue + 1) ?? .done }
            }
            .buttonStyle(.pill(step == .practice && practice.isEmpty ? .secondary : .primary, large: true))  // Überspringen ist nicht das Ziel
            .keyboardShortcut(.defaultAction)
            .disabled(!canContinue)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 16)
        .overlay(alignment: .top) { RowDivider() }
    }

    private var nextTitle: String {
        switch step {
        case .done: return L("Los geht’s")
        case .practice where practice.isEmpty: return L("Überspringen")
        default: return L("Weiter")
        }
    }

    private var canContinue: Bool {
        switch step {
        case .microphone: return state.microphone
        case .accessibility: return state.accessibility
        default: return true  // Modell und Übung: der Download läuft auch ohne Warten weiter
        }
    }

    // MARK: Bausteine

    private func stepLayout<Content: View>(_ title: String, _ text: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).pageTitleStyle().accessibilityAddTraits(.isHeader)
            Text(text).font(.system(size: 14)).foregroundStyle(Theme.quiet)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 7)
            content().padding(.top, 20)
        }
    }

    private func point(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            RowDivider()
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(title).font(.rowTitle).foregroundStyle(Theme.ink).frame(width: 104, alignment: .leading)
                Text(text).font(.row).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 12)
        }
        .accessibilityElement(children: .combine)
    }

    private func success(_ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 16)).foregroundStyle(.green).accessibilityHidden(true)
            Text(text).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.ink)
        }
    }

    private func waiting(_ text: String) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(text).font(.detail).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func problem(_ text: String) -> some View {
        Text(text).font(.row).foregroundStyle(Theme.accentText).fixedSize(horizontal: false, vertical: true)
    }

    private func instruction(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text("\(number)").font(.time.weight(.semibold)).foregroundStyle(Theme.ink).frame(width: 20, alignment: .leading)
            Text(text).font(.row).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    /// So sieht die Zeile in den Systemeinstellungen aus, die man dort sucht.
    private var switchPicture: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return VStack(alignment: .leading, spacing: 7) {
            Footnote(L("So sieht es in den Systemeinstellungen aus:"))
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 26, height: 26)
                Text("Steno").font(.row).foregroundStyle(Theme.ink)
                Spacer()
                Capsule().fill(Color.accentColor).frame(width: 34, height: 20)
                    .overlay(alignment: .trailing) { Circle().fill(.white).padding(2.5) }
            }
            .padding(.horizontal, 12)
            .frame(width: 300, height: 44)
            .background(Theme.well, in: shape)
        }
        .accessibilityHidden(true)  // Schritt 2 sagt dasselbe
    }

    private func tip(_ keys: [String], _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                KeyCombo(keys: keys).frame(width: 88, alignment: .leading)
                Text(text).font(.row).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 8)
            RowDivider()
        }
    }

    private func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

// MARK: - Bühne

/// Das Band oben im Ton der Seitenleiste. Es zeigt zu jedem Schritt, worum es geht, statt eines Symbols.
private struct Stage: View {
    let step: Step
    @ObservedObject var state: AppState
    @ObservedObject var models: ModelStore
    let spoken: String
    @State private var written = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Desk()
            Group {
                switch step {
                case .welcome: SignMark(progress: written ? 1 : 0).frame(width: 88, height: 71)
                case .language: greetings
                case .microphone: Waveform(active: state.microphone && !reduceMotion).opacity(state.microphone ? 1 : 0.45)
                case .accessibility: insertion
                case .model: SignMark(progress: modelProgress).frame(width: 88, height: 71)
                case .practice: KeyCap(key: state.hotKey.symbol, size: .hero).scaleEffect(1.35)
                case .done: menuBar
                }
            }
            .padding(.top, 14)
            .transition(.opacity)
            .id(step)
        }
        .frame(height: 150)
        .overlay(alignment: .bottom) { RowDivider() }
        .accessibilityHidden(true)
        // Zur Begrüßung schreibt sich das Zeichen selbst.
        .task { withAnimation(reduceMotion ? nil : .easeInOut(duration: 1.5).delay(0.25)) { written = true } }
    }

    /// Dasselbe Hallo in jeder Sprache; die gewählte leuchtet, bei „automatisch erkennen“ alle.
    private var greetings: some View {
        let words: [(SpeechLanguage, String)] = [(.german, "Hallo"), (.swissGerman, "Grüezi"), (.english, "Hello"),
                                                 (.french, "Bonjour"), (.italian, "Ciao"), (.spanish, "Hola")]
        return HStack(alignment: .firstTextBaseline, spacing: 18) {
            ForEach(words, id: \.1) { language, word in
                let chosen = state.language == language || state.language == .automatic
                Text(word)
                    .font(.system(size: 24, weight: .medium, design: .serif))
                    .foregroundStyle(Theme.ink.opacity(chosen ? 1 : 0.28))
            }
        }
        .animation(.easeOut(duration: 0.2), value: state.language)
    }

    /// Taste, dann ein Textfeld mit Cursor: Dafür braucht Steno die Freigabe.
    private var insertion: some View {
        HStack(spacing: 20) {
            KeyCap(key: state.hotKey.symbol, size: .hero)
            Image(systemName: "arrow.right").font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.quiet)
            HStack(spacing: 7) {
                Capsule().fill(Theme.ink.opacity(0.7)).frame(width: 46, height: 5)
                Capsule().fill(Theme.ink.opacity(0.7)).frame(width: 28, height: 5)
                Rectangle().fill(Theme.accent).frame(width: 2, height: 22)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .frame(width: 176, height: 44)
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.track))
        }
    }

    private var modelProgress: Double {
        switch models.download {
        case .loading(let model, let received): return Double(received) / Double(max(1, model.bytes))
        case .checking: return 1
        case .idle, .failed: return models.active != nil ? 1 : 0
        }
    }

    /// Ein Stück Menüleiste, in dem das Symbol von Steno hervorsticht.
    private var menuBar: some View {
        HStack(spacing: 20) {
            Image(systemName: "wifi").foregroundStyle(Theme.ink.opacity(0.4))
            Image(systemName: "battery.75percent").foregroundStyle(Theme.ink.opacity(0.4))
            Image(nsImage: Glyph.idle).renderingMode(.template).resizable().scaledToFit().frame(width: 26, height: 26)
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 11)
                .frame(height: 36)
                .background(Theme.selection, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.ink.opacity(0.4))
            Image(systemName: "switch.2").foregroundStyle(Theme.ink.opacity(0.4))
        }
        .font(.system(size: 18, weight: .medium))
        .padding(.horizontal, 26)
        .frame(height: 54)
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.hairline))
    }
}

/// Die Stimme als Linie, groß; bewegt sich nur, wenn sie soll.
private struct Waveform: View {
    let active: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !active)) { context in
            let time = active ? context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1_000) : 0
            Path { path in
                let width = 300.0, middle = 35.0
                path.move(to: CGPoint(x: 0, y: middle))
                for x in stride(from: 2, through: width, by: 2) {
                    let loudness = 0.55 + 0.45 * sin(time * 1.3) * cos(time * 0.7)
                    let wave = sin(x * 0.11 - time * 5) * 0.7 + sin(x * 0.047 - time * 3 + 1) * 0.3
                    path.addLine(to: CGPoint(x: x, y: middle + pow(sin(.pi * x / width), 2) * wave * loudness * 32))
                }
            }
            .stroke(LinearGradient(stops: [.init(color: Theme.hairline, location: 0), .init(color: Theme.ink, location: 0.3),
                                           .init(color: Theme.ink, location: 0.7), .init(color: Theme.hairline, location: 1)],
                                   startPoint: .leading, endPoint: .trailing),
                    style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        }
        .frame(width: 300, height: 70)
    }
}
