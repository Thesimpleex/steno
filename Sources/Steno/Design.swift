import AppKit
import SwiftUI

// Gestaltung für alle Fenster. Drei Regeln:
// 1. Gesprochenes steht in Serifen (New York), alles andere in der Systemschrift. So sieht man auf einen Blick, was
//    diktiert oder gesagt wurde und was Bedienung ist.
// 2. Linien statt Karten: Gruppen trennt eine feine Linie. Flächen gibt es nur für Felder, Auswahl und Hinweise.
// 3. Rot heißt „es wird aufgenommen“ (dazu Markierungen, Fehler und Löschen). Hauptaktionen und Links sind Tinte.

enum Theme {
    /// Signalrot – für Flächen, nicht für Schrift.
    static let accent = Color(red: 1.0, green: 0.29, blue: 0.24)
    /// Rot für Schrift: im Hellen dunkler, damit es gut lesbar bleibt (Kontrast ≥ 4,5 : 1).
    static let accentText = dynamic(light: NSColor(srgbRed: 0.75, green: 0.16, blue: 0.12, alpha: 1),
                                    dark: NSColor(srgbRed: 1.0, green: 0.48, blue: 0.42, alpha: 1))
    /// „Bereit“: im Hellen dunkler, damit der Punkt auch auf der durchscheinenden Seitenleiste zu sehen ist (Kontrast ≥ 3 : 1).
    static let ready = dynamic(light: NSColor(srgbRed: 0.10, green: 0.50, blue: 0.24, alpha: 1), dark: NSColor(srgbRed: 0.30, green: 0.82, blue: 0.42, alpha: 1))
    /// Aufnahme-Anzeige, hell oder dunkel. Beides Glas, dessen Helligkeit mit dem Hintergrund schwankt; deshalb kräftiger als sonst.
    static let onGlass = dynamic(light: NSColor(white: 0.06, alpha: 1), dark: .white)
    /// Vorläufiger Text und Hinweise (Kontrast ≥ 4,5 : 1).
    static let onGlassQuiet = dynamic(light: NSColor(white: 0.06, alpha: 0.64), dark: NSColor(white: 1, alpha: 0.7))
    /// Der Aufnahmepunkt (Kontrast ≥ 3 : 1).
    static let accentOnGlass = dynamic(light: NSColor(srgbRed: 0.77, green: 0.14, blue: 0.10, alpha: 1),
                                       dark: NSColor(srgbRed: 1.0, green: 0.48, blue: 0.42, alpha: 1))
    static let ink = dynamic(light: NSColor(srgbRed: 0.10, green: 0.095, blue: 0.09, alpha: 1), dark: NSColor(white: 0.95, alpha: 1))
    static let onInk = dynamic(light: .white, dark: NSColor(white: 0.08, alpha: 1))
    /// Erklärungen, Zeiten, Platzhalter: leiser als Tinte, aber auch klein noch gut lesbar (Kontrast ≥ 4,5 : 1).
    static let quiet = dynamic(light: NSColor(srgbRed: 0.40, green: 0.39, blue: 0.375, alpha: 1),
                               dark: NSColor(srgbRed: 0.66, green: 0.65, blue: 0.63, alpha: 1))
    /// Dasselbe auf dem durchscheinenden Rand, dessen Helligkeit mit dem Schreibtisch schwankt: etwas kräftiger.
    static let deskText = dynamic(light: NSColor(srgbRed: 0.31, green: 0.30, blue: 0.285, alpha: 1),
                                  dark: NSColor(srgbRed: 0.80, green: 0.79, blue: 0.77, alpha: 1))
    static let page = dynamic(light: .white, dark: NSColor(srgbRed: 0.125, green: 0.121, blue: 0.117, alpha: 1))
    static let sidebar = dynamic(light: NSColor(srgbRed: 0.965, green: 0.961, blue: 0.953, alpha: 1),
                                 dark: NSColor(srgbRed: 0.082, green: 0.079, blue: 0.076, alpha: 1))
    /// Kante des Blatts, auf dem jede Seite steht.
    static let sheetEdge = dynamic(light: NSColor(srgbRed: 0.16, green: 0.13, blue: 0.08, alpha: 0.10), dark: NSColor(white: 1, alpha: 0.10))
    /// Tastenkappe: Licht von oben, darunter ihr Sockel.
    static let capTop = dynamic(light: .white, dark: NSColor(srgbRed: 0.235, green: 0.228, blue: 0.220, alpha: 1))
    static let capBottom = dynamic(light: NSColor(srgbRed: 0.965, green: 0.958, blue: 0.945, alpha: 1),
                                   dark: NSColor(srgbRed: 0.170, green: 0.165, blue: 0.159, alpha: 1))
    static let capEdge = dynamic(light: NSColor(srgbRed: 0.16, green: 0.13, blue: 0.08, alpha: 0.16), dark: NSColor(white: 1, alpha: 0.14))
    static let capBase = dynamic(light: NSColor(srgbRed: 0.800, green: 0.785, blue: 0.760, alpha: 1), dark: NSColor(white: 0.02, alpha: 1))
    /// Vertiefte Flächen: Eingabefelder, Hinweise, ruhige Knöpfe.
    static let well = dynamic(light: NSColor(srgbRed: 0.16, green: 0.13, blue: 0.08, alpha: 0.055), dark: NSColor(white: 1, alpha: 0.075))
    /// Unter der Maus und für die gewählte Seite in der Seitenleiste.
    static let hover = dynamic(light: NSColor(srgbRed: 0.16, green: 0.13, blue: 0.08, alpha: 0.035), dark: NSColor(white: 1, alpha: 0.045))
    static let selection = dynamic(light: NSColor(srgbRed: 0.16, green: 0.13, blue: 0.08, alpha: 0.085), dark: NSColor(white: 1, alpha: 0.11))
    static let hairline = dynamic(light: NSColor(srgbRed: 0.16, green: 0.13, blue: 0.08, alpha: 0.12), dark: NSColor(white: 1, alpha: 0.12))
    /// Rand eines aktiven Felds und einer gewählten Kachel – deutlich sichtbar (Kontrast ≥ 3 : 1).
    static let focus = dynamic(light: NSColor(srgbRed: 0.10, green: 0.095, blue: 0.09, alpha: 0.62), dark: NSColor(white: 1, alpha: 0.62))
    static let track = dynamic(light: NSColor(srgbRed: 0.16, green: 0.13, blue: 0.08, alpha: 0.24), dark: NSColor(white: 1, alpha: 0.24))
    /// Ausgeschalteter Schalter: Auch er muss sich vom Papier abheben (Kontrast ≥ 3 : 1).
    static let switchedOff = dynamic(light: NSColor(srgbRed: 0.16, green: 0.13, blue: 0.08, alpha: 0.5), dark: NSColor(white: 1, alpha: 0.36))

    private static func dynamic(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light })
    }
}

/// Alle Schriftgrößen der App. Wer eine neue braucht, nimmt eine von diesen.
extension Font {
    static let pageTitle = Font.system(size: 28, weight: .semibold, design: .serif)
    /// Das letzte Diktat auf der Startseite.
    static let quote = Font.system(size: 21, design: .serif)
    /// Der Tag vor einem Meeting auf der Startseite.
    static let dayNumber = Font.system(size: 20, weight: .medium, design: .serif).monospacedDigit()
    /// Was jemand gesagt hat.
    static let spoken = Font.system(size: 15, design: .serif)
    static let rowTitle = Font.system(size: 13, weight: .medium)
    static let row = Font.system(size: 13)
    static let detail = Font.system(size: 12)
    static let time = Font.system(size: 12).monospacedDigit()
}

extension View {
    /// Große Serifen laufen von Haus aus etwas weit.
    func pageTitleStyle() -> some View { font(.pageTitle).tracking(-0.4).foregroundStyle(Theme.ink) }
}

// MARK: - Flächen und Überschriften

/// Hellt eine Zeile unter der Maus auf. Die Fläche steht seitlich über, der Text bleibt auf der Linie der Überschrift.
struct RowHover: ViewModifier {
    let active: Bool

    func body(content: Content) -> some View {
        content.background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Theme.hover)
                .padding(.horizontal, -12)
                .opacity(active ? 1 : 0)
        }
    }
}

extension View {
    func rowHover(_ active: Bool) -> some View { modifier(RowHover(active: active)) }
}

struct PageHeader<Trailing: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text(title).pageTitleStyle().fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                Text(subtitle).font(.row).foregroundStyle(Theme.quiet)
            }
            Spacer(minLength: 16)
            trailing
        }
    }
}

extension PageHeader where Trailing == EmptyView {
    init(title: String, subtitle: String) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
    }
}

/// Zeile in einer Gruppe: Titel und Erklärung links, Bedienelement rechts.
struct Row<Trailing: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.row)
                if let detail {
                    Text(detail).font(.detail).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 16)
            trailing
        }
        .frame(minHeight: 28)
        .padding(.vertical, 9)
    }
}

struct RowDivider: View {
    var inset: CGFloat = 0

    var body: some View {
        Rectangle().fill(Theme.hairline).frame(height: 1).padding(.leading, inset)
    }
}

/// Hinweistext unter einer Gruppe.
struct Footnote: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.detail).foregroundStyle(Theme.quiet).lineSpacing(1)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Leere Seite: was hier stehen wird und was man dafür tut.
struct EmptyNote<Action: View>: View {
    let title: String
    var text: String?
    @ViewBuilder var action: Action

    var body: some View {
        VStack(spacing: 7) {
            Text(title).font(.system(size: 18, weight: .medium, design: .serif)).foregroundStyle(Theme.ink)
            if let text {
                Text(text).font(.row).foregroundStyle(Theme.quiet).multilineTextAlignment(.center).lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 360)
            }
            action.padding(.top, 9)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 56)
    }
}

extension EmptyNote where Action == EmptyView {
    init(title: String, text: String? = nil) {
        self.init(title: title, text: text) { EmptyView() }
    }
}

// MARK: - Bedienelemente

/// Kapsel-Knopf: Tinte für die Hauptaktion, zart hinterlegt für alles andere, `plain` erst unter der Maus.
struct PillButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, destructive, plain }
    var kind = Kind.secondary
    var large = false

    func makeBody(configuration: Configuration) -> some View {
        Label(configuration: configuration, kind: kind, large: large)
    }

    private struct Label: View {
        let configuration: ButtonStyleConfiguration
        let kind: Kind
        let large: Bool
        @Environment(\.isEnabled) private var enabled
        @State private var hovering = false

        private var text: Color {
            guard enabled else { return Theme.quiet }
            switch kind {
            case .primary: return Theme.onInk
            case .destructive: return Theme.accentText
            case .secondary, .plain: return Theme.ink
            }
        }

        /// Ein gesperrter Knopf verliert seine Farbe, statt nur blasser zu werden.
        private var fill: Color {
            switch kind {
            case .primary: return enabled ? Theme.ink : Theme.well
            case .secondary, .destructive: return Theme.well
            case .plain: return hovering && enabled ? Theme.well : .clear
            }
        }

        var body: some View {
            configuration.label
                .font(.system(size: large ? 13 : 12, weight: .medium))
                .lineLimit(1)
                .padding(.horizontal, large ? 17 : 12)
                .frame(height: large ? 32 : 28)  // so hoch wie die Felder bzw. wie Suche und Auswahlmenüs
                .foregroundStyle(text)
                .background(fill, in: Capsule())
                .background(hovering && enabled && kind != .plain && kind != .primary ? Theme.hover : .clear, in: Capsule())
                .opacity(!enabled ? 0.7 : configuration.isPressed ? 0.7 : hovering && kind == .primary ? 0.86 : 1)
                .contentShape(Capsule())
                .contentShape(.focusEffect, Capsule())
                .onHover { hovering = $0 }
        }
    }
}

extension ButtonStyle where Self == PillButtonStyle {
    static var pill: PillButtonStyle { PillButtonStyle() }
    static func pill(_ kind: PillButtonStyle.Kind, large: Bool = false) -> PillButtonStyle { PillButtonStyle(kind: kind, large: large) }
}

/// Runder Knopf, der nur aus einem Symbol besteht. Braucht immer einen Namen – als Hilfe und für VoiceOver.
struct IconButton: View {
    let symbol: String
    let name: String
    var size: CGFloat = 26
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.45, weight: .medium))
                .foregroundStyle(hovering && enabled ? Theme.ink : Theme.quiet)
                .frame(width: size, height: size)
                .background(hovering && enabled ? Theme.selection : .clear, in: Circle())
                .contentShape(Circle())
                .contentShape(.focusEffect, Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(name)
        .accessibilityLabel(name)
    }
}

/// Kopiert und zeigt kurz ein Häkchen.
struct CopyButton: View {
    let copy: () -> Void
    @Binding var copied: Bool

    var body: some View {
        IconButton(symbol: copied ? "checkmark" : "doc.on.doc", name: copied ? L("Kopiert") : L("Kopieren")) {
            copyAndConfirm(copy, $copied)
        }
    }
}

func copyAndConfirm(_ copy: () -> Void, _ copied: Binding<Bool>) {
    copy()
    copied.wrappedValue = true
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied.wrappedValue = false }
}

/// Schalter in Tinte statt in Rot: Eingeschaltet ist weder ein Fehler noch eine Aufnahme.
struct InkToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Knob(configuration: configuration)
            .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }

    private struct Knob: View {
        let configuration: ToggleStyleConfiguration
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            let on = configuration.isOn
            Button {
                withAnimation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.85)) { configuration.isOn.toggle() }
            } label: {
                Capsule()
                    .fill(on ? Theme.ink : Theme.switchedOff)
                    .frame(width: 34, height: 20)
                    .overlay(alignment: on ? .trailing : .leading) {
                        Circle().fill(on ? Theme.onInk : .white).padding(2.5).shadow(color: .black.opacity(on ? 0 : 0.2), radius: 1, y: 0.5)
                    }
                    .contentShape(Capsule())
                    .contentShape(.focusEffect, Capsule())
            }
            .buttonStyle(.plain)
            .opacity(enabled ? 1 : 0.45)
        }
    }
}

extension ToggleStyle where Self == InkToggleStyle {
    static var ink: InkToggleStyle { InkToggleStyle() }
}

/// Auswahlmenü als ruhige Kapsel statt des Systemknopfs mit farbigem Pfeil; die gewählte Zeile trägt ein Häkchen.
struct PillPicker<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(value: Value, label: String)]
    @State private var hovering = false

    var body: some View {
        Menu {
            Picker(title, selection: $selection) {
                ForEach(options, id: \.value) { Text($0.label).tag($0.value) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 7) {
                Text(options.first { $0.value == selection }?.label ?? "")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(Theme.quiet)
            }
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(Theme.well, in: Capsule())
            .background(hovering ? Theme.hover : .clear, in: Capsule())
            .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .contentShape(.focusEffect, Capsule())
        .onHover { hovering = $0 }
        .accessibilityLabel(title)
        .accessibilityValue(options.first { $0.value == selection }?.label ?? "")
    }
}

extension View {
    /// Eigener Platzhalter: Der von macOS wird heller, sobald das Feld aktiv ist – gerade dann, wenn man ihn lesen will.
    func placeholder(_ text: String, when empty: Bool) -> some View {
        overlay(alignment: .topLeading) {
            if empty { Text(text).foregroundStyle(Theme.quiet).lineLimit(1).allowsHitTesting(false).accessibilityHidden(true) }
        }
    }
}

/// Eingabefeld mit ruhiger Fläche und klarem Rand, solange es aktiv ist.
struct InputField: View {
    let placeholder: String
    @Binding var text: String
    /// Wer den Cursor selbst setzen will, gibt hier seinen eigenen Fokus mit.
    var focus: FocusState<Bool>.Binding?
    var onSubmit: () -> Void = {}
    @FocusState private var ownFocus: Bool
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let focused = focus?.wrappedValue ?? ownFocus
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        TextField(placeholder, text: $text, prompt: Text(""))
            .textFieldStyle(.plain)
            .placeholder(placeholder, when: text.isEmpty)
            .accessibilityLabel(placeholder)
            .font(.row)
            .foregroundStyle(Theme.ink)
            .focused(focus ?? $ownFocus)
            .onSubmit(onSubmit)
            .padding(.horizontal, 11)
            .frame(height: 32)
            .background(Theme.well, in: shape)
            .overlay(shape.strokeBorder(focused ? Theme.focus : .clear, lineWidth: 1))
            .opacity(enabled ? 1 : 0.6)
    }
}

/// Suchfeld; ⌘F setzt den Cursor hinein, Esc leert es.
struct SearchField: View {
    @Binding var text: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.quiet)
            TextField(L("Durchsuchen"), text: $text, prompt: Text(""))
                .textFieldStyle(.plain)
                .placeholder(L("Durchsuchen"), when: text.isEmpty)
                .accessibilityLabel(L("Durchsuchen"))
                .foregroundStyle(Theme.ink)
                .focused($focused)
                .onExitCommand { if text.isEmpty { focused = false } else { text = "" } }
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.quiet) }
                    .buttonStyle(.plain)
                    .help(L("Suche leeren"))
                    .accessibilityLabel(L("Suche leeren"))
            }
        }
        .font(.row)
        .padding(.horizontal, 11)
        .frame(width: 200, height: 28)
        .background(Theme.well, in: Capsule(style: .circular))
        .overlay(Capsule(style: .circular).strokeBorder(focused ? Theme.focus : .clear, lineWidth: 1))
        .background {
            Button("") { focused = true }.keyboardShortcut("f", modifiers: .command).opacity(0).accessibilityHidden(true)
        }
    }
}

/// Wort im Wörterbuch als entfernbare Kapsel.
struct Chip: View {
    let text: String
    let remove: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 5) {
            Text(text).font(.system(size: 13, weight: .medium)).lineLimit(1)
            Button(action: remove) {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(hovering ? Theme.ink : Theme.quiet)
                    .frame(width: 18, height: 18)
                    .background(hovering ? Theme.selection : .clear, in: Circle())
                    .contentShape(Circle())
                    .contentShape(.focusEffect, Circle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .help(L("Entfernen"))
            .accessibilityLabel(L("%@ entfernen", text))
        }
        .padding(.leading, 12)
        .padding(.trailing, 5)
        .frame(height: 28)
        .background(Theme.well, in: Capsule())
    }
}

/// Reiht Elemente nebeneinander und bricht um, wenn die Zeile voll ist.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        let height = rows.last.map { $0.y + $0.height } ?? 0
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.items {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: bounds.minY + row.y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [(items: [Int], y: CGFloat, width: CGFloat, height: CGFloat)] {
        var rows: [(items: [Int], y: CGFloat, width: CGFloat, height: CGFloat)] = []
        var items: [Int] = [], x: CGFloat = 0, y: CGFloat = 0, height: CGFloat = 0
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if !items.isEmpty, x + size.width > width {
                rows.append((items, y, x - spacing, height))
                y += height + spacing
                items = []
                x = 0
                height = 0
            }
            items.append(index)
            x += size.width + spacing
            height = max(height, size.height)
        }
        if !items.isEmpty { rows.append((items, y, x - spacing, height)) }
        return rows
    }
}

// MARK: - Symbole

struct StatusDot: View {
    let ok: Bool

    var body: some View {
        Circle().fill(ok ? Theme.ready : .orange).frame(width: 7, height: 7).accessibilityHidden(true)
    }
}

/// Roter Punkt für „es wird aufgenommen“; pulsiert, außer bei „Bewegung reduzieren“ und in einer gesperrten Ansicht – die
/// liegt gerade verdeckt unter einer anderen.
struct RecordingDot: View {
    var size: CGFloat = 7
    var pulsing = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Group {
            if pulsing, enabled, !reduceMotion { Pulse() } else { Circle().fill(Theme.accent) }
        }
        .frame(width: size, height: size)
        .allowsHitTesting(false)  // sonst finge der Punkt Klicks auf den Knopf ab, in dem er liegt
        .accessibilityHidden(true)
    }

    /// Bewegt sich in Core Animation statt in SwiftUI: Das zeichnete sonst mit jedem Bild das ganze Fenster neu, und ein
    /// Meeting dauert lange.
    private struct Pulse: NSViewRepresentable {
        func makeNSView(context: Context) -> NSView { PulseView() }
        func updateNSView(_ view: NSView, context: Context) {}
    }

    private final class PulseView: NSView {
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.backgroundColor = NSColor(Theme.accent).cgColor
        }

        required init?(coder: NSCoder) { fatalError("nur aus dem Code") }

        override func layout() {
            super.layout()
            layer?.cornerRadius = bounds.height / 2
        }

        /// Animationen gehen verloren, wenn die Ansicht das Fenster verlässt.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = 0.35
            pulse.toValue = 1
            pulse.duration = 0.7
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            pulse.isRemovedOnCompletion = false
            pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer?.add(pulse, forKey: "pulse")
        }
    }
}

/// Eine Taste wie auf der Tastatur: Kappe mit feiner Kante und kleinem Schatten nach unten.
struct KeyCap: View {
    enum Size {
        case small, large, hero

        var font: CGFloat { switch self { case .small: return 12; case .large: return 15; case .hero: return 24 } }
        var width: CGFloat { switch self { case .small: return 24; case .large: return 34; case .hero: return 48 } }
        var height: CGFloat { switch self { case .small: return 22; case .large: return 30; case .hero: return 44 } }
        var radius: CGFloat { switch self { case .small: return 5; case .large: return 7; case .hero: return 10 } }
    }

    let key: String
    var size = Size.small
    var onDark = false
    var pressed = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size.radius, style: .continuous)
        let depth: CGFloat = size == .hero ? 3 : size == .large ? 1.5 : 1
        Text(key)
            .font(.system(size: size.font, weight: .medium))
            .foregroundStyle(onDark ? Color.white : Theme.ink)
            .padding(.horizontal, size.radius * 0.8)
            .frame(minWidth: size.width, minHeight: size.height)
            .background {
                if onDark {
                    shape.fill(Color.white.opacity(0.14)).shadow(color: .black.opacity(0.5), radius: 0, y: 1)
                } else {
                    shape.fill(LinearGradient(colors: [Theme.capTop, Theme.capBottom], startPoint: .top, endPoint: .bottom))
                }
            }
            .overlay(shape.strokeBorder(onDark ? Color.white.opacity(0.18) : Theme.capEdge))
            .offset(y: pressed ? depth * 0.7 : 0)
            .background {
                // Sockel: Die Kappe steht darauf und sinkt beim Drücken hinein.
                if !onDark {
                    shape.fill(Theme.capBase).offset(y: depth)
                        .shadow(color: .black.opacity(size == .hero ? 0.14 : 0.06), radius: pressed ? depth * 0.6 : depth * 2, y: depth)
                }
            }
    }
}

struct KeyCombo: View {
    let keys: [String]
    var size = KeyCap.Size.small

    var body: some View {
        HStack(spacing: 4) { ForEach(keys.indices, id: \.self) { KeyCap(key: keys[$0], size: size) } }
    }
}

/// Ein Umriss aus `Mark` als SwiftUI-Form.
struct MarkShape: Shape {
    let outline: Mark.Outline

    func path(in rect: CGRect) -> Path { Path(outline.fitted(in: rect)) }
}

/// Das Zeichen in Tinte. Mit `progress` unter 1 ist es erst so weit geschrieben, der Rest steht blass da.
struct SignMark: View, Animatable {
    var progress: Double = 1

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        ZStack {
            if progress < 1 {
                MarkShape(outline: Mark.ink).fill(Theme.ink.opacity(0.12))
                ForEach(Mark.pieces.indices, id: \.self) { piece(Mark.pieces[$0]) }
            } else {
                MarkShape(outline: Mark.ink).fill(Theme.ink)
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder private func piece(_ piece: Mark.Piece) -> some View {
        let written = (progress - piece.range.lowerBound) / (piece.range.upperBound - piece.range.lowerBound)
        if written > 0 {
            MarkShape(outline: piece.ink).fill(Theme.ink)
                .mask {
                    GeometryReader { geo in
                        let scale = min(geo.size.width / piece.stroke.size.width, geo.size.height / piece.stroke.size.height)
                        MarkShape(outline: piece.stroke).trim(from: 0, to: min(1, written))
                            .stroke(style: StrokeStyle(lineWidth: piece.strokeWidth * scale, lineCap: .round, lineJoin: .round))
                    }
                }
        }
    }
}

/// Zeichen und Schriftzug nebeneinander auf einer Grundlinie.
struct Brand: View {
    /// Höhe des S.
    var height: CGFloat = 14

    var body: some View {
        let word = Mark.word.size, scale = height / word.height
        HStack(alignment: .bottom, spacing: height * 0.5) {
            MarkShape(outline: height < 24 ? Mark.small : Mark.ink).fill(Theme.ink)
                .frame(width: height * 1.6, height: height * 1.29)
            MarkShape(outline: Mark.word).fill(Theme.ink)
                .frame(width: word.width * scale, height: height)
                .padding(.bottom, height * 0.03)
        }
        .accessibilityElement()
        .accessibilityLabel("Steno")
        .accessibilityAddTraits(.isImage)
    }
}

// MARK: - Taste

/// Auswahl der Diktier-Taste mit dem, was man über die gewählte wissen sollte.
struct HotKeyPicker: View {
    @Binding var selection: HotKey
    var compact = false

    private var detail: String {
        ([compact ? nil : L("Halten zum Diktieren, zweimal tippen zum freihändigen Diktieren."), selection.note] as [String?])
            .compactMap { $0 }.joined(separator: " ")
    }

    var body: some View {
        Row(title: L("Diktier-Taste"), detail: detail.isEmpty ? nil : detail) {
            PillPicker(title: L("Diktier-Taste"), selection: $selection, options: HotKey.allCases.map { ($0, $0.name) })
        }
    }
}

// MARK: - Fenster

/// Leere Flächen der eigenen Titelleiste: Fenster ziehen, Doppelklick wie in den Systemeinstellungen festgelegt.
struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            if event.clickCount == 2 {
                switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
                case "Minimize": window.performMiniaturize(nil)
                case "None": break
                default: window.performZoom(nil)
                }
            } else {
                window.performDrag(with: event)
            }
        }
    }
}
