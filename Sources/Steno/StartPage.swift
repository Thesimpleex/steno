import AppKit
import SwiftUI

private extension String {
    var wordCount: Int { split(whereSeparator: \.isWhitespace).count }
}

/// Zuerst die Taste, dann das zuletzt Gesagte, dann Meetings. Die Anleitung steht unten: Man braucht sie nur am Anfang.
struct StartPage: View {
    @ObservedObject var state: AppState
    let navigation: Navigation
    @ObservedObject var meeting: MeetingSession
    @ObservedObject var library: MeetingLibrary
    @ObservedObject private var history = HistoryStore.shared
    /// Die Diktier-Taste ist gerade unten.
    @State private var pressed = false

    var body: some View {
        PageScroll {
            hero
            if !state.ready { setup }
            if meeting.state != .idle { liveMeeting }

            // Wer noch nie diktiert hat, braucht zuerst die Anleitung.
            let dictated = history.retentionDays > 0 && !history.entries.isEmpty
            if dictated { recentDictations } else { guide }
            // Solange ein Meeting läuft, geht es hier nur darum.
            if meeting.state == .idle, !library.items.isEmpty { recentMeetings }
            if dictated { guide }
        }
        .onAppear { library.reload() }
    }

    private var key: String { state.hotKey.symbol }

    // MARK: Kopf

    /// „⌥ halten und sprechen.“ – der Satz trägt die Taste mitten im Text, je nach Sprache an anderer Stelle.
    private var hero: some View {
        let parts = L("%@ halten und sprechen.", "\u{1}").components(separatedBy: "\u{1}")
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                // Der ganze Satz wird kleiner, wenn er neben dem Knopf nicht passt – nicht nur eines seiner Teile.
                ViewThatFits(in: .horizontal) {
                    ForEach([34, 30, 26, 22], id: \.self) { headline(parts, size: $0) }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L("%@ halten und sprechen.", state.hotKey.name))
                .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if meeting.state == .idle { startMeeting }
            }
            // Links oder rechts sieht man der Kappe nicht an; ihr Zeichen steht schon darüber.
            Text(state.hotKey.plainName + " · " + L("Der Text erscheint am Cursor, in jeder App."))
                .font(.row).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
            VoiceLine(speaking: pressed).padding(.top, 14)
        }
        .background(KeyWatcher(key: state.hotKey, pressed: $pressed))
    }

    private func headline(_ parts: [String], size: CGFloat) -> some View {
        HStack(spacing: size * 0.35) {
            if let before = parts.first, !before.isEmpty { Text(before.trimmingCharacters(in: .whitespaces)) }
            KeyCap(key: key, size: .hero, pressed: pressed)
            if let after = parts.last, !after.isEmpty { Text(after.trimmingCharacters(in: .whitespaces)) }
        }
        .font(.system(size: size, weight: .semibold, design: .serif))
        .tracking(-0.6)
        .foregroundStyle(Theme.ink)
        .lineLimit(1)
        .fixedSize()
    }

    /// Nimmt sofort auf und ist deshalb ein Knopf mit rotem Punkt, keine Zeile zum Weiterklicken.
    private var startMeeting: some View {
        Button {
            meeting.start()
            showMeeting()
        } label: {
            HStack(spacing: 7) {
                Circle().fill(Theme.accent).frame(width: 7, height: 7)
                Text(L("Meeting starten"))
            }
        }
        .buttonStyle(.pill)
        .fixedSize()
        .help(L("Mikrofon und Mac-Ton, mit Zeitstempel – alles bleibt auf diesem Mac."))
    }

    // MARK: Einrichtung

    private var steps: [(done: Bool, title: String, detail: String, button: String, action: () -> Void)] {
        [(state.modelReady, L("Sprachmodell"), state.modelStatus, L("Auswählen …"), { navigation.page = .settings }),
         (state.accessibility, L("Bedienungshilfen"), L("Damit Steno die Taste erkennt und Text einfügen kann."),
          L("Erlauben"), state.requestAccessibility),
         (state.microphone, L("Mikrofon"), L("Wird nur während einer Aufnahme genutzt."), L("Erlauben"), state.requestMicrophone)]
    }

    private var setup: some View {
        let steps = self.steps
        let done = steps.filter(\.done).count
        return TitledGroup(title: L("Einrichtung abschließen")) {
            Text(L("%lld von %lld erledigt", done, steps.count)).font(.time).foregroundStyle(Theme.quiet)
        } content: {
            ForEach(steps.indices, id: \.self) { i in
                if i > 0 { RowDivider(inset: 34) }
                HStack(spacing: 12) {
                    Image(systemName: steps[i].done ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 17))
                        .foregroundStyle(steps[i].done ? Color.green : Theme.quiet)
                        .frame(width: 22)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(steps[i].title).font(.rowTitle)
                        Text(steps[i].detail).font(.detail).foregroundStyle(Theme.quiet).lineLimit(2)
                    }
                    Spacer(minLength: 12)
                    if !steps[i].done {
                        Button(steps[i].button, action: steps[i].action).buttonStyle(.pill(.primary))
                            .accessibilityLabel(steps[i].button + ", " + steps[i].title)
                    }
                }
                .frame(minHeight: 32)
                .padding(.vertical, 9)
            }
        }
    }

    // MARK: Zuletzt diktiert

    private var recentDictations: some View {
        let today = history.entries.filter { Calendar.current.isDateInToday($0.date) }.reduce(0) { $0 + $1.text.wordCount }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                SectionTitle(L("Zuletzt diktiert"))
                Spacer(minLength: 12)
                Text(L("Wörter heute: %@", today.formatted())).font(.time).foregroundStyle(Theme.quiet)
            }
            ForEach(Array(history.entries.prefix(3).enumerated()), id: \.element.id) { index, entry in
                if index == 0 {
                    LatestDictation(entry: entry) { navigation.page = .history }
                } else {
                    RowDivider(inset: index == 1 ? 0 : DictationRow<EmptyView>.textInset)
                    RecentDictation(entry: entry) { navigation.page = .history }
                }
            }
        }
    }

    // MARK: Meetings

    private var recentMeetings: some View {
        TitledGroup(title: L("Letzte Meetings")) {
            ForEach(Array(library.items.prefix(3).enumerated()), id: \.element.id) { index, item in
                if index > 0 { RowDivider(inset: DatedMeeting.textInset) }
                DatedMeeting(info: item.info) {
                    navigation.meeting = item
                    navigation.page = .meetings
                }
            }
        }
    }

    private var liveMeeting: some View {
        let running = meeting.state == .running
        return TitledGroup(title: running ? L("Meeting läuft") : L("Schreibt noch auf …")) {
            if running {
                HStack(spacing: 7) {
                    RecordingDot(size: 8)
                    MeetingClock(since: meeting.info.startedAt).foregroundStyle(Theme.ink)
                }
            } else {
                ProgressView().controlSize(.small)
            }
        } content: {
            MeetingRow(info: meeting.info, action: showMeeting)
        }
    }

    private func showMeeting() {
        navigation.meeting = nil  // sonst verdeckt ein offenes Meeting „Startet …“ und Startfehler
        navigation.page = .meetings
    }

    // MARK: Anleitung

    /// Doppelt so breit wie die Spalte mit den Zeiten.
    private static let keyInset = 2 * DictationRow<EmptyView>.textInset

    private var guide: some View {
        TitledGroup(title: L("So diktierst du")) {
            mode([key], L("Halten"), L("Taste halten, sprechen, loslassen – der Text erscheint am Cursor."))
            RowDivider(inset: Self.keyInset)
            mode([key, key], L("Freihändig"), L("Zweimal tippen und frei sprechen. Einmal tippen beendet."))
            RowDivider(inset: Self.keyInset)
            mode(["⌃", "⌥", "V"], L("Erneut einfügen"), L("Fügt das letzte Diktat erneut ein – etwa wenn es im falschen Fenster landete."))
            RowDivider()
            Footnote(L("Return während der Aufnahme schickt den Text nach dem Einfügen gleich ab. ⌘Q schließt nur das Fenster, ⌥⌘Q beendet Steno."))
                .padding(.top, 13)
        }
    }

    private func mode(_ keys: [String], _ title: String, _ text: String) -> some View {
        HStack(alignment: .center, spacing: 0) {
            KeyCombo(keys: keys).frame(width: Self.keyInset, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.rowTitle)
                Text(text).font(.detail).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 11)
        .accessibilityElement(children: .combine)
    }
}

/// Die Stimme als Linie: links schwingt sie, nach rechts wird sie zur Schreiblinie. Beim Öffnen kommt sie zur Ruhe, und solange
/// die Diktier-Taste unten ist, schwingt sie mit.
private struct VoiceLine: View {
    let speaking: Bool
    private static let calm = 0.6
    /// Weg der Welle je Sekunde, solange gesprochen wird.
    private static let pace = 7.0
    @State private var amplitude = Self.calm
    @State private var phase = 0.0
    /// Zurückgelegter Weg aus früherem Halten; während des Haltens kommt die Zeit seit `since` dazu.
    @State private var travelled = 0.0
    @State private var since: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: since == nil)) { context in
            Wave(offset: travelled + way(until: context.date), amplitude: amplitude, phase: phase)
                .stroke(LinearGradient(stops: [.init(color: Theme.ink, location: 0), .init(color: Theme.ink, location: 0.22),
                                               .init(color: Theme.hairline, location: 0.55)], startPoint: .leading, endPoint: .trailing),
                        style: StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round))
        }
        .frame(height: 30)
        .accessibilityHidden(true)
        .task {  // erst nach dem ersten Aufbau, sonst bewegt sich die ganze Seite mit
            guard !reduceMotion else { return }
            phase = -9
            withAnimation(.easeOut(duration: 2.2)) { phase = 0 }
        }
        .onChange(of: speaking) { _, speaking in
            guard !reduceMotion || since != nil else { return }
            if speaking {
                since = .now
                withAnimation(.easeOut(duration: 0.25)) { amplitude = 1.6 }
            } else {
                // Nach 10π wiederholt sich die Welle; so bleibt die Zahl klein.
                travelled = (travelled + way(until: .now)).truncatingRemainder(dividingBy: 10 * .pi)
                since = nil
                withAnimation(.easeOut(duration: 0.9)) { amplitude = Self.calm; phase += 2 }  // läuft aus, statt stehen zu bleiben
            }
        }
    }

    private func way(until date: Date) -> Double {
        since.map { max(0, date.timeIntervalSince($0)) * Self.pace } ?? 0
    }

    private struct Wave: Shape {
        /// Springt mit der Uhr und wird deshalb nicht überblendet.
        var offset: Double
        var amplitude: Double
        var phase: Double

        var animatableData: AnimatablePair<Double, Double> {
            get { AnimatablePair(amplitude, phase) }
            set { amplitude = newValue.first; phase = newValue.second }
        }

        func path(in rect: CGRect) -> Path {
            let calm = rect.width * 0.46  // ab hier ist die Linie gerade
            let phase = phase + offset
            return Path { path in
                path.move(to: CGPoint(x: rect.minX, y: rect.midY))
                for x in stride(from: 1.5, through: calm, by: 1.5) {
                    let t = x / calm
                    let envelope = pow(sin(.pi * pow(t, 0.55)), 2)
                    let wave = sin(x * 0.145 - phase) * 0.72 + sin(x * 0.061 - phase * 0.6 + 1.1) * 0.28
                    path.addLine(to: CGPoint(x: rect.minX + x, y: rect.midY - envelope * wave * amplitude * rect.height * 0.29))
                }
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            }
        }
    }
}

/// Meldet, ob die Diktier-Taste unten ist, solange dieses Fenster vorn ist. Zum Diktieren selbst hat das keinen Bezug.
private struct KeyWatcher: NSViewRepresentable {
    let key: HotKey
    @Binding var pressed: Bool

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.key = key
        context.coordinator.report = { if pressed != $0 { pressed = $0 } }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var key = HotKey.leftOption
        var report: (Bool) -> Void = { _ in }
        private var monitor: Any?
        private var interruptions: [NSObjectProtocol] = []

        init() {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
                if let self { report(UInt64(event.modifierFlags.rawValue) & key.flag != 0) }
                return event
            }
            // Wird das Programm gewechselt oder ist ein Menü offen, kommt das Loslassen hier nicht an.
            interruptions = [NSApplication.didResignActiveNotification, NSMenu.didEndTrackingNotification].map {
                NotificationCenter.default.addObserver(forName: $0, object: nil, queue: .main) { [weak self] _ in self?.report(false) }
            }
        }

        deinit {
            if let monitor { NSEvent.removeMonitor(monitor) }
            interruptions.forEach(NotificationCenter.default.removeObserver)
        }
    }
}

/// Wann ein Diktat war: heute die Uhrzeit, sonst der Tag.
private func shortTime(_ date: Date) -> String {
    if Calendar.current.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
    if Calendar.current.isDateInYesterday(date) { return L("Gestern") }
    return date.formatted(.dateTime.day().month(.twoDigits))
}

/// Das jüngste Diktat, groß gesetzt: Das Gesagte ist der Blickfang der Seite.
private struct LatestDictation: View {
    let entry: HistoryEntry
    let action: () -> Void
    @State private var hovering = false
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button(action: action) {
                Text(entry.text)
                    .font(.quote).tracking(-0.2).lineSpacing(6).foregroundStyle(Theme.ink)
                    .lineLimit(4).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L("Verlauf"))
            HStack(spacing: 6) {
                Text(shortTime(entry.date)).font(.time).foregroundStyle(Theme.quiet).help(MeetingFormat.day(entry.date))
                CopyButton(copy: { TextInsertion.copy(entry.text) }, copied: $copied)
            }
            .frame(height: 22)
        }
        .padding(.top, 14)
        .padding(.bottom, 16)
        .rowHover(hovering)
        .onHover { hovering = $0 }
    }
}

/// Ein letztes Diktat. Ein Klick öffnet den Verlauf, rechts lässt es sich gleich kopieren.
private struct RecentDictation: View {
    let entry: HistoryEntry
    let action: () -> Void

    var body: some View {
        DictationRow(time: shortTime(entry.date), copy: { TextInsertion.copy(entry.text) }) {
            Button(action: action) {
                Text(entry.text).lineLimit(2).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L("Verlauf"))
        }
        .help(MeetingFormat.day(entry.date))
    }
}
