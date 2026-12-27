import AppKit
import SwiftUI

extension Settings {
    /// Was beim nächsten Meeting aufgenommen wird; beim ersten Mal beides.
    static var meetingSources: MeetingSources {
        get {
            (UserDefaults.standard.object(forKey: "meetingQuellen") as? Int).map(MeetingSources.init(rawValue:))
                ?? [.microphone, .systemAudio]
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "meetingQuellen") }
    }
}

extension MeetingSession {
    /// Datum und Uhrzeit stehen ohnehin im Ordnernamen und in der Liste.
    static var defaultTitle: String { L("Meeting") }

    /// So starten Meetings-Seite und Startseite: mit den gemerkten Quellen, ohne Titel als „Meeting“.
    func start(title: String = "", done: @escaping (Error?) -> Void = { _ in }) {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        start(title: name.isEmpty ? Self.defaultTitle : name, sources: Settings.meetingSources, done: done)
    }
}

/// Die Ablage der Meetings anzeigen, wechseln und im Finder öffnen – für die Meetings-Seite und die Einstellungen.
enum MeetingFolder {
    static var displayPath: String { (MeetingStore.root.path as NSString).abbreviatingWithTildeInPath }

    /// Fragt nach einem anderen Ordner; true, wenn er gewechselt wurde.
    static func choose() -> Bool {
        let panel = NSOpenPanel()
        panel.message = L("Hier legt Steno die Meetings ab.")
        panel.prompt = L("Wählen")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = MeetingStore.root
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        Settings.meetingFolder = url.path
        return true
    }

    /// Vor dem ersten Meeting gibt es den Ordner noch nicht – dann wird er angelegt, damit das Finder-Fenster aufgeht.
    static func reveal() {
        try? FileManager.default.createDirectory(at: MeetingStore.root, withIntermediateDirectories: true)
        NSWorkspace.shared.open(MeetingStore.root)
    }
}

struct MeetingsPage: View {
    @ObservedObject var navigation: Navigation
    @ObservedObject var meeting: MeetingSession
    @ObservedObject var library: MeetingLibrary
    let recordings: RecordingImport
    @State private var title = ""
    @State private var sources = Settings.meetingSources
    @State private var dropTargeted = false

    var body: some View {
        // Ein Protokoll lässt sich auch während eines Meetings öffnen, etwa aus dem Menü; zurück geht es dann zum laufenden.
        // Das bleibt so lange darunter bestehen, sonst wäre eine angefangene Notiz weg.
        ZStack(alignment: .top) {
            if meeting.state != .idle {
                MeetingRunningView(meeting: meeting)
                    .opacity(navigation.meeting == nil ? 1 : 0)
                    .disabled(navigation.meeting != nil)
                    .accessibilityHidden(navigation.meeting != nil)
            }
            if let item = navigation.meeting {
                MeetingDetailView(item: item, library: library, navigation: navigation)
            } else if meeting.state == .idle {
                idle
            }
        }
        .onAppear { library.reload() }
        .onChange(of: meeting.state) { _, state in
            if state == .idle { library.reload() }
        }
    }

    private var idle: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 24) {
                PageHeader(title: L("Meetings"), subtitle: L("Gespräche mit Zeitstempel mitschreiben."))
                startForm
                RecordingDropArea(targeted: dropTargeted, choose: recordings.choose)
            }
            RecordingList(recordings: recordings) { navigation.meeting = $0 }
            MeetingList(library: library, navigation: navigation)
        }
        // Nicht `dropDestination(for: URL.self)`: Das nähme auch Links aus dem Browser an.
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            recordings.add(providers)
            return true
        }
    }

    // MARK: Starten

    private var startForm: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                InputField(placeholder: L("Titel (freiwillig)"), text: $title, onSubmit: start)
                    .accessibilityLabel(L("Titel"))
                Button(action: start) {
                    HStack(spacing: 8) {
                        // Der Start dauert beim ersten Mal ein paar Sekunden; so sieht man, dass etwas passiert.
                        if meeting.isStarting {
                            ProgressView().controlSize(.small)
                            Text(L("Startet …"))
                        } else {
                            Circle().fill(Theme.accent).frame(width: 7, height: 7)
                            Text(L("Meeting starten"))
                        }
                    }
                }
                .buttonStyle(.pill(.primary, large: true))
                .disabled(meeting.isStarting)
            }
            if let failure = meeting.startError { MeetingBanner(text: failure) }
            HStack(spacing: 24) {
                sourceSwitch(L("Mikrofon"), help: L("Deine Stimme"), source: .microphone)
                sourceSwitch(L("Mac-Ton"), help: L("Was der Mac abspielt: Teams, Zoom, der Browser …"), source: .systemAudio)
            }
            Footnote(L("Nimm nur auf, wenn alle Beteiligten zustimmen (§ 201 StGB)."))
        }
    }

    private func sourceSwitch(_ name: String, help: String, source: MeetingSources) -> some View {
        let isOn = Binding(get: { sources.contains(source) }, set: { on in
            if on { sources.insert(source) } else { sources.remove(source) }
            Settings.meetingSources = sources
            meeting.startError = nil
        })
        return HStack(spacing: 9) {
            Toggle(name, isOn: isOn).toggleStyle(.ink)
            Text(name).font(.row).accessibilityHidden(true)
        }
        .help(help)
    }

    private func start() {
        meeting.start(title: title) { error in
            if error == nil { title = "" }
        }
    }
}

/// Die früheren Meetings mit Suche und der Zeile zur Ablage. Eigene Ansicht, damit Tippen im Titelfeld nicht jedes Mal
/// die Suche in der Ablage neu anstößt.
private struct MeetingList: View {
    @ObservedObject var library: MeetingLibrary
    @ObservedObject var navigation: Navigation
    @State private var query = ""
    @State private var folder = MeetingFolder.displayPath

    var body: some View {
        let items = library.items(matching: query)
        VStack(alignment: .leading, spacing: 0) {
            if library.items.isEmpty {
                EmptyNote(title: L("Noch keine Meetings."),
                          text: L("Jedes beendete Meeting steht danach hier, mit allem Gesagten und deinen Notizen."))
                RowDivider()
            } else {
                TitledGroup(title: L("Frühere Meetings")) {
                    SearchField(text: $query)
                } content: {
                    if items.isEmpty {
                        EmptyNote(title: L("Nichts gefunden.")) {
                            Button(L("Suche leeren")) { query = "" }.buttonStyle(.pill)
                        }
                        RowDivider()
                    }
                    ForEach(items) { item in
                        DatedMeeting(info: item.info) { navigation.meeting = item }
                        RowDivider(inset: item.id == items.last?.id ? 0 : DatedMeeting.textInset)
                    }
                }
            }
            folderLine.padding(.top, 10)
        }
    }

    private var folderLine: some View {
        HStack(spacing: 2) {
            Image(systemName: "folder").font(.system(size: 12)).padding(.trailing, 7).accessibilityHidden(true)
            Text(folder).lineLimit(1).truncationMode(.middle).help(folder)
            Spacer(minLength: 12)
            Button(L("Ändern …")) {
                if MeetingFolder.choose() {
                    folder = MeetingFolder.displayPath
                    library.reload()
                }
            }
            Button(L("Im Finder zeigen"), action: MeetingFolder.reveal).padding(.trailing, -12)
        }
        .buttonStyle(.pill(.plain))
        .font(.detail)
        .foregroundStyle(Theme.quiet)
    }
}
