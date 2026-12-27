import AppKit
import SwiftUI

/// Die Laufzeit eines Meetings, jede Sekunde neu.
struct MeetingClock: View {
    let since: Date
    var font = Font.system(size: 13, weight: .medium).monospacedDigit()

    var body: some View {
        TimelineView(.periodic(from: since, by: 1)) { context in
            Text(MeetingMarkdown.timestamp(context.date.timeIntervalSince(since))).font(font)
        }
    }
}

/// Die Seite, solange ein Meeting läuft: Zeitleiste, Notizfeld, Pegel und „Beenden“.
struct MeetingRunningView: View {
    @ObservedObject var meeting: MeetingSession
    @State private var note = ""
    @FocusState private var noteFocused: Bool
    @FocusState private var participantsFocused: Bool

    private var running: Bool { meeting.state == .running }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            participants.padding(.top, 14)
            RowDivider()
            PeopleBar(info: meeting.info, edit: meeting.editPeople, undo: meeting.undoPeople).padding(.top, 14)
            if let problem = meeting.problem { MeetingBanner(text: problem).padding(.top, 12) }
            timeline
            if running {
                VStack(alignment: .leading, spacing: 8) {
                    InputField(placeholder: L("Notiz hinzufügen …"), text: $note, focus: $noteFocused, onSubmit: submit)
                    // Zeilengrenze statt `fixedSize`: Diese Seite liegt in keinem Scrollbereich, und ein Text, der bei Breite 0
                    // dutzende Zeilen bräuchte, triebe sonst die Mindesthöhe des Fensters hoch.
                    Text(L("Return speichert die Notiz. „!“ am Anfang macht eine Aufgabe, ein leeres Return setzt eine Markierung."))
                        .font(.detail).foregroundStyle(Theme.quiet).lineLimit(2)
                }
            }
        }
        .padding(EdgeInsets(top: PageLayout.insets.top, leading: PageLayout.insets.leading, bottom: 20, trailing: PageLayout.insets.trailing))
        .frame(maxWidth: PageLayout.maxWidth)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear { noteFocused = running }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text(meeting.info.title).pageTitleStyle().lineLimit(2).help(meeting.info.title).accessibilityAddTraits(.isHeader)
                status
            }
            .layoutPriority(1)  // sonst teilt sich der Titel den Platz mit dem leeren Raum und wird abgeschnitten
            Spacer(minLength: 16)
            if running {
                Button(action: meeting.stop) {
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 2, style: .continuous).fill(Theme.accent).frame(width: 9, height: 9)
                        Text(L("Beenden"))
                    }
                }
                .buttonStyle(.pill(.primary, large: true))
                .fixedSize()  // „Beenden“ bleibt ganz, auch neben einem langen Titel
            }
        }
    }

    @ViewBuilder private var status: some View {
        if running {
            HStack(spacing: 18) {
                HStack(spacing: 7) {
                    RecordingDot(size: 8)
                    MeetingClock(since: meeting.info.startedAt)
                }
                if meeting.info.sources.contains(.microphone) {
                    HStack(spacing: 8) {
                        Text(L("Du")).speakerName(.you)
                        VoiceTrace(level: CGFloat(meeting.levels.you), color: Theme.ink).frame(width: 44, height: 18).accessibilityHidden(true)
                    }
                }
                if meeting.info.sources.contains(.systemAudio) {
                    HStack(spacing: 8) {
                        OthersName(meeting: meeting, submitted: { noteFocused = true })
                        VoiceTrace(level: CGFloat(meeting.levels.others), color: Theme.ink, shift: 2.4).frame(width: 44, height: 18).accessibilityHidden(true)
                    }
                }
            }
            .frame(height: 20)
            .fixedSize(horizontal: true, vertical: false)
        } else {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(L("Das Ende des Gesprächs wird noch aufgeschrieben …")).font(.row).foregroundStyle(Theme.quiet)
            }
            .frame(height: 20)
        }
    }

    /// Eine Zeile zum Ausfüllen, kein Kasten: Wer teilnimmt, trägt man einmal ein und schaut dann auf die Mitschrift.
    private var participants: some View {
        HStack(spacing: 10) {
            Text(L("Teilnehmer")).font(.detail).foregroundStyle(Theme.quiet).accessibilityHidden(true)
            TextField(L("Teilnehmer"), text: Binding(get: { meeting.info.participants }, set: meeting.setParticipants),
                      prompt: Text(""))
                .textFieldStyle(.plain)
                .placeholder(L("Namen eintragen"), when: meeting.info.participants.isEmpty)
                .accessibilityLabel(L("Teilnehmer"))
                .foregroundStyle(Theme.ink)
                .font(.row)
                .focused($participantsFocused)
                .onSubmit { noteFocused = true }
                .disabled(!running)
        }
        .frame(height: 34)
        .overlay(alignment: .bottom) {
            if participantsFocused { Rectangle().fill(Theme.focus).frame(height: 1) }
        }
    }

    private var timeline: some View {
        FollowingScroll {
            MeetingTimeline(entries: meeting.entries, info: meeting.info, folder: meeting.folder,
                            remove: { meeting.remove($0) }, edit: meeting.editPeople)
                .equatable()
                .padding(.top, 20)
                .padding(.bottom, 14)
        }
        // Was nach oben hinausläuft, wird unter der Linie leiser, statt mitten in der Zeile abzureißen.
        .overlay(alignment: .top) {
            LinearGradient(stops: [.init(color: Theme.page, location: 0.2), .init(color: Theme.page.opacity(0), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: 26).allowsHitTesting(false)
        }
        .overlay {
            if meeting.entries.isEmpty {
                Text(L("Sobald jemand spricht, erscheint der Text hier.")).font(.spoken).foregroundStyle(Theme.quiet)
            }
        }
        .frame(minHeight: 160, maxHeight: .infinity)
    }

    private func submit() {
        meeting.addNote(note)
        note = ""
    }
}

/// Eine Meldung, die man nicht übersieht – beim Start und während des Meetings. Fehlt eine Freigabe, führt ein Knopf
/// gleich an die richtige Stelle der Systemeinstellungen.
struct MeetingBanner: View {
    let text: String

    private var pane: String? {
        switch text {
        case MeetingError.systemAudioDenied.errorDescription: return "Privacy_AudioCapture"
        case MeetingError.microphoneDenied.errorDescription: return "Privacy_Microphone"
        default: return nil
        }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 12)).accessibilityHidden(true)
            Text(text).font(.system(size: 12, weight: .medium)).lineLimit(6)  // das Ende sagt, wo man es einschaltet
            Spacer(minLength: 8)
            if let pane {
                Button(L("Systemeinstellungen öffnen")) {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
                }
                .buttonStyle(.pill)
                .fixedSize()
            }
        }
        .foregroundStyle(Theme.accentText)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// Der Name der Anderen im Kopf, geschrieben wie in der Zeitleiste; ein Klick macht ihn bearbeitbar.
private struct OthersName: View {
    @ObservedObject var meeting: MeetingSession
    /// Nach Return: der Cursor soll zurück ins Notizfeld.
    let submitted: () -> Void
    @State private var editing = false
    @FocusState private var focused: Bool

    /// Gemessen statt „so breit wie der Text“: Ein Textfeld richtet seine Breite nicht nach dem Inhalt, und ein langer
    /// Name soll die Kopfzeile nicht sprengen.
    private var width: CGFloat { min(speakerNameWidth(meeting.info.othersLabel) + 4, 130) }

    var body: some View {
        Group {
            if editing {
                TextField(L("Andere"), text: Binding(get: { meeting.info.othersName }, set: meeting.rename(others:)))
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onSubmit {
                        editing = false
                        submitted()
                    }
                    .onAppear { focused = true }
                    .onChange(of: focused) { if !focused { editing = false } }
                    .frame(width: max(width, 90))
                    .overlay(alignment: .bottom) { Rectangle().fill(Theme.focus).frame(height: 1).offset(y: 3) }
            } else {
                Button { editing = true } label: {
                    HStack(spacing: 5) {
                        Text(meeting.info.othersLabel).frame(width: width, alignment: .leading)
                        Image(systemName: "pencil").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.quiet)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(meeting.info.distinctPeople.isEmpty ? L("So heißen die anderen im Protokoll")
                                                          : L("So heißen im Protokoll alle, deren Stimme unsicher ist"))
            }
        }
        .speakerName(.others)
    }
}
