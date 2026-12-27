import AppKit
import SwiftUI

// Durchscheinende Flächen. Der Schleier über dem Material ist so gewählt, dass jede Schrift auch vor Weiß, Schwarz und kräftigen
// Farben mindestens 4,5 : 1 Kontrast hat – wer ihn oder ein Material ändert, muss das nachmessen.

/// Dürfen Flächen durchscheinen? Nur, wenn weder die Einstellung noch die Bedienungshilfen von macOS dagegen sprechen.
@propertyWrapper struct Translucent: DynamicProperty {
    @AppStorage(Settings.translucentKey) private var wanted = true
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    /// Aus für Vorschaubilder: Ohne Schreibtisch dahinter bliebe vom Material nur Grau.
    static var available = true

    var wrappedValue: Bool { Self.available && wanted && !reduceTransparency && contrast == .standard }
}

/// Material von macOS, durch das weich schimmert, was hinter dem Fenster liegt.
struct BehindWindow: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    var state = NSVisualEffectView.State.followsWindowActiveState

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = state
        return view
    }

    /// Folgt dem Farbschema der Umgebung: Die Aufnahme-Anzeige kann hell sein, während das System dunkel ist.
    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.appearance = NSAppearance(named: context.environment.colorScheme == .dark ? .darkAqua : .aqua)
    }
}

/// Der Tisch, auf dem die Blätter liegen: Seitenleiste und Rand des Fensters. Hier steht Schrift auf der ganzen Fläche, deshalb
/// das ruhige Seitenleisten-Material auch dort, wo es das neuere Glas gibt: Dieses ist vor dunklen Bildern zu durchsichtig.
struct Desk: View {
    @Translucent private var translucent
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if translucent {
            BehindWindow(material: .sidebar).overlay(Theme.sidebar.opacity(scheme == .dark ? 0.3 : 0.15))
        } else {
            Theme.sidebar
        }
    }
}

/// Glas für die Aufnahme-Anzeige, hell oder dunkel je nach Farbschema der Umgebung.
struct OverlayGlass<Outline: Shape>: View {
    let shape: Outline
    /// Nur dunkel: Von oben bis hier bleibt es tiefschwarz, damit an der Notch kein Übergang zu sehen ist.
    var solid: CGFloat = 0
    /// Wirft einen Schatten. Die schmale dunkle Leiste an der Notch gehört zum Bildschirmrand und wirft keinen.
    var lifted = true
    @Translucent private var translucent
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            OuterShadow(shape: shape, opacity: scheme == .dark ? 0.35 : 0.2, radius: 14, y: 6).opacity(lifted ? 1 : 0)
            if translucent { material }
            if scheme == .dark { dark } else { light }
        }
    }

    @ViewBuilder private var material: some View {
        if #available(macOS 26, *) {
            Color.clear.glassEffect(.regular, in: shape)
        } else {
            BehindWindow(material: scheme == .dark ? .hudWindow : .popover, state: .active).clipShape(shape)
        }
    }

    // MARK: Hell

    @ViewBuilder private var light: some View {
        if translucent {
            // Zwei Lagen: Die erste hebt nur, was dunkler ist als sie. So wird das Glas vor dunklem Grund von selbst dichter und
            // bleibt vor hellem und buntem durchsichtig.
            shape.fill(Color(white: 0.80)).blendMode(.lighten)
            shape.fill(.white.opacity(0.5))
        } else {
            shape.fill(Color(white: 0.98))
        }
        shape.stroke(LinearGradient(colors: [.white.opacity(0.95), .white.opacity(0.35)], startPoint: .top, endPoint: .bottom), lineWidth: 2)
            .clipShape(shape)
        shape.stroke(.black.opacity(translucent ? 0.1 : 0.22), lineWidth: 0.5)
    }

    // MARK: Dunkel

    /// Das klassische Material ist über Weiß heller und braucht mehr.
    private static var veil: Double {
        if #available(macOS 26, *) { 0.69 } else { 0.64 }
    }

    @ViewBuilder private var dark: some View {
        shape.fill(.black.opacity(translucent ? Self.veil : 1))
        if translucent, solid > 0 {
            VStack(spacing: 0) {
                Color.black.frame(height: solid)
                LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: 30)
                Spacer(minLength: 0)
            }
            .clipShape(shape)
        }
        // Licht von oben fängt sich in der Kante; an der Notch erst unterhalb der Leiste.
        shape.stroke(LinearGradient(colors: [.white.opacity(0.34), .white.opacity(0.1)], startPoint: .top, endPoint: .bottom), lineWidth: 1.5)
            .clipShape(shape)
            .mask {
                VStack(spacing: 0) {
                    if solid > 0 {
                        Color.clear.frame(height: solid)
                        LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 30)
                    }
                    Color.black
                }
            }
    }
}

/// Schatten nur außerhalb der Form: Unter einer durchscheinenden Fläche würde er sie sonst eintrüben.
struct OuterShadow<Outline: Shape>: View {
    let shape: Outline
    let opacity: Double
    let radius: CGFloat
    let y: CGFloat

    var body: some View {
        shape.fill(.black)
            // Etwas kleiner als die Form: Sonst bliebe vom geglätteten Rand eine dunkle Haarlinie stehen.
            .overlay(shape.stroke(.black, lineWidth: 2).blendMode(.destinationOut))
            .compositingGroup()
            .shadow(color: .black.opacity(opacity), radius: radius, y: y)
            .overlay(shape.fill(.black).blendMode(.destinationOut))
            .compositingGroup()
    }
}
