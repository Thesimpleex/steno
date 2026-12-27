import AppKit
import SwiftUI

enum Page: Hashable, CaseIterable {
    case start, meetings, history, dictionary, settings

    var title: String {
        switch self {
        case .start: return L("Start")
        case .meetings: return L("Meetings")
        case .history: return L("Verlauf")
        case .dictionary: return L("Wörterbuch")
        case .settings: return L("Einstellungen")
        }
    }

    var symbol: String {
        switch self {
        case .start: return "house"
        case .meetings: return "person.2"
        case .history: return "clock"
        case .dictionary: return "character.book.closed"
        case .settings: return "gearshape"
        }
    }
}

final class MainWindow: NSObject, NSWindowDelegate {
    private let state: AppState
    private let models: ModelStore
    private let meeting: MeetingSession
    private let library: MeetingLibrary
    private let recordings: RecordingImport
    private let navigation = Navigation()
    private var window: NSWindow?

    init(state: AppState, models: ModelStore, meeting: MeetingSession, library: MeetingLibrary, recordings: RecordingImport) {
        self.state = state
        self.models = models
        self.meeting = meeting
        self.library = library
        self.recordings = recordings
    }

    func show(_ page: Page) {
        // „Meeting starten …“ im Menü landet sonst in einem zuvor geöffneten Meeting statt beim Startformular.
        if page == .meetings { navigation.meeting = nil }
        navigation.page = page
        if window == nil {
            let window = Self.makeWindow(RootView(navigation: navigation, state: state, models: models,
                                                  meeting: meeting, library: library, recordings: recordings))
            window.delegate = self
            window.center()
            self.window = window
        }
        // Solange das Fenster offen ist, mit Dock-Symbol und über ⌘⇥ erreichbar.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    /// Öffnet ein bestimmtes Protokoll.
    func show(_ item: MeetingLibrary.Item) {
        show(.meetings)
        navigation.meeting = item
    }

    /// Eine leere Symbolleiste macht die Titelleiste 52 pt hoch: Die Fensterknöpfe sitzen dann mit etwas Luft über der
    /// Seitenleiste, die SwiftUI selbst bis an den oberen Rand zeichnet.
    static func makeWindow<Content: View>(_ content: Content) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 880, height: 620),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "Steno"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.toolbar = NSToolbar(identifier: "steno.main")
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: content)
        return window
    }

    func close() { window?.performClose(nil) }

    func windowWillClose(_ notification: Notification) {
        hideDockIconIfLastWindow(closing: notification.object as? NSWindow)
    }
}

final class Navigation: ObservableObject {
    @Published var page = Page.start
    /// Das geöffnete Meeting auf der Meetings-Seite; ohne eines zeigt die Seite die Liste.
    @Published var meeting: MeetingLibrary.Item?
}

struct RootView: View {
    @ObservedObject var navigation: Navigation
    @ObservedObject var state: AppState
    let models: ModelStore
    @ObservedObject var meeting: MeetingSession
    @ObservedObject var library: MeetingLibrary
    let recordings: RecordingImport

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(navigation: navigation, state: state, meeting: meeting)
            Group {
                switch navigation.page {
                case .start: StartPage(state: state, navigation: navigation, meeting: meeting, library: library)
                case .meetings: MeetingsPage(navigation: navigation, meeting: meeting, library: library, recordings: recordings)
                case .history: HistoryPage(state: state, navigation: navigation)
                case .dictionary: DictionaryPage()
                case .settings: SettingsPage(state: state, models: models)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .mask(TitleBarFade())
            .overlay(alignment: .top) { WindowDragArea().frame(height: 22) }
            .modifier(Sheet())
        }
        .background(Desk())
        // Hier statt am Fenster: NSHostingView leitet die Mindestgröße aus dem Inhalt ab und überschreibt `minSize`.
        // Dazu kommen 52 pt Titelleiste.
        .frame(minWidth: 780, minHeight: 488)
        .ignoresSafeArea(edges: .top)
        // Ein neues Meeting zeigt sich selbst, nicht ein zuvor geöffnetes. Endet es, bleibt offen, was man gerade liest.
        .onChange(of: meeting.state) { _, state in
            if state == .running { navigation.meeting = nil }
        }
    }
}

/// Die Seite liegt als Blatt Papier auf dem Tisch, den Fenster und Seitenleiste bilden.
private struct Sheet: ViewModifier {
    /// Folgt der Rundung des Fensters, die seit macOS 26 deutlich größer ist.
    private static let radius: CGFloat = if #available(macOS 26, *) { 17 } else { 9 }

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
        content
            .background(Theme.page)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Theme.sheetEdge).allowsHitTesting(false))
            .background(OuterShadow(shape: shape, opacity: 0.09, radius: 5, y: 1.5))
            .padding(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 8))
    }
}

/// Maske für den Inhalt: Was unter die Titelleiste oder an die Unterkante scrollt, läuft weich aus, statt abzureißen.
private struct TitleBarFade: View {
    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: 22)
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 16)
            Color.black
            LinearGradient(colors: [.black, .black.opacity(0.1)], startPoint: .top, endPoint: .bottom).frame(height: 16)
        }
    }
}

/// Oben die Marke, darunter die Seiten; unten Einstellungen und der Zustand der App – auf jeder Seite sichtbar.
private struct Sidebar: View {
    @ObservedObject var navigation: Navigation
    @ObservedObject var state: AppState
    @ObservedObject var meeting: MeetingSession

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Color.clear.frame(height: 54)  // Platz für die Fensterknöpfe
            Brand().padding(.leading, 9).padding(.bottom, 20)
            ForEach(Page.allCases.filter { $0 != .settings }, id: \.self, content: item)
            Spacer(minLength: 16)
            item(.settings)
            Rectangle().fill(Theme.hairline).frame(height: 1).padding(.horizontal, 8).padding(.vertical, 6)
            SidebarStatus(state: state, meeting: meeting) { open(meeting.state == .idle ? .start : .meetings) }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 12)
        .frame(width: 200)
        .frame(maxHeight: .infinity)
        .background(WindowDragArea())
    }

    private func item(_ page: Page) -> some View {
        let number = (Page.allCases.firstIndex(of: page) ?? 0) + 1
        return SidebarItem(page: page, selected: navigation.page == page) { open(page) }
            .keyboardShortcut(KeyEquivalent(Character(String(number))), modifiers: .command)
            .help(page.title + " (⌘\(number))")
    }

    private func open(_ page: Page) {
        if meeting.state != .idle { navigation.meeting = nil }  // ein offenes Protokoll verdeckt sonst das laufende Meeting
        navigation.page = page
    }
}

private struct SidebarItem: View {
    let page: Page
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: page.symbol)
                    .symbolVariant(selected ? .fill : .none)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(selected ? Theme.ink : Theme.deskText)
                    .frame(width: 20)
                Text(page.title)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(Theme.ink)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 31)
            .background(selected ? Theme.selection : hovering ? Theme.hover : .clear, in: shape)
            .contentShape(shape)
            .contentShape(.focusEffect, shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Bereitschaft der App und das geladene Modell – oder, solange aufgenommen wird, ein Hinweis darauf mit Laufzeit.
private struct SidebarStatus: View {
    @ObservedObject var state: AppState
    @ObservedObject var meeting: MeetingSession
    let action: () -> Void
    @State private var hovering = false

    private var title: String {
        switch meeting.state {
        case .running: return L("Meeting läuft")
        case .finishing: return L("Schreibt noch auf …")
        case .idle: return state.ready ? L("Bereit") : L("Einrichtung offen")
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        let recording = meeting.state == .running
        Button(action: action) {
            HStack(alignment: .top, spacing: 9) {
                Group {
                    switch meeting.state {
                    case .running: RecordingDot()
                    case .finishing: ProgressView().controlSize(.mini)
                    case .idle: StatusDot(ok: state.ready)
                    }
                }
                .frame(width: 20, height: 15)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.ink)
                    Group {
                        if recording {
                            MeetingClock(since: meeting.info.startedAt, font: .time)
                        } else {
                            Text(state.modelName ?? state.modelStatus)
                        }
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.deskText)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 44)
            .background(hovering ? Theme.hover : .clear, in: shape)
            .contentShape(shape)
            .contentShape(.focusEffect, shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(state.modelStatus)
    }
}

/// Einheitlicher Seitenrahmen: gleiche Ränder und Breite auf jeder Seite.
enum PageLayout {
    static let maxWidth: CGFloat = 740
    static let insets = EdgeInsets(top: 48, leading: 40, bottom: 48, trailing: 40)
}

struct PageScroll<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 36) { content }
                .padding(PageLayout.insets)
                .frame(maxWidth: PageLayout.maxWidth)
                .frame(maxWidth: .infinity)
        }
    }
}

/// Überschrift über einer feinen Linie, darunter der Inhalt; rechts Platz für das, was zur ganzen Gruppe gehört.
struct TitledGroup<Trailing: View, Content: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content

    init(title: String, @ViewBuilder trailing: () -> Trailing, @ViewBuilder content: () -> Content) {
        self.title = title
        self.trailing = trailing()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                SectionTitle(title)
                Spacer(minLength: 12)
                trailing
            }
            .frame(minHeight: 20)
            .padding(.bottom, 9)
            RowDivider()
            content
        }
    }
}

extension TitledGroup where Trailing == EmptyView {
    init(title: String, @ViewBuilder content: () -> Content) {
        self.init(title: title, trailing: { EmptyView() }, content: content)
    }
}
