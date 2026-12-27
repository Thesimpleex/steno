import SwiftUI

/// Führt eine Änderung an den Personen aus.
typealias PeopleEdit = (PeopleChange) -> Void

/// Der Name vor einem Abschnitt, solange sich Personen unterscheiden lassen: Ein Klick gibt den Abschnitt jemand anderem.
struct SpeakerMenu: View {
    let entry: MeetingEntry
    let info: MeetingInfo
    /// Die Abschnitte, für die der Name steht: alles bis zum nächsten Sprecher.
    let run: [MeetingEntry.ID]
    let edit: PeopleEdit
    @State private var renaming = false
    @State private var hovering = false

    private var person: MeetingPerson? { info.people?.first { $0.id == entry.person } }

    var body: some View {
        Menu {
            Section(L("Hier spricht")) { choices(for: Set(run)) }
            if run.count > 1 {
                Menu(L("Nur der erste Absatz")) { choices(for: [entry.id]) }
            }
            if let person {
                Divider()
                Button(L("%@ umbenennen …", info.name(of: person.id))) { renaming = true }
                MergeMenu(person: person, info: info, edit: edit)
            }
        } label: {
            Text(info.speakerName(of: entry)).speakerName(.others)
                // Erst unter der Maus zeigt sich, dass der Name ein Menü ist: Beim Lesen lenkte der Pfeil nur ab.
                .overlay(alignment: .trailing) {
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.quiet)
                        .offset(x: 12).opacity(hovering ? 1 : 0)
                }
                .contentShape(Rectangle())
        }
        .onHover { hovering = $0 }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .help(L("Einer anderen Person geben oder umbenennen"))
        .popover(isPresented: $renaming, arrowEdge: .bottom) {
            if let person {
                RenameField(person: person, info: info, edit: edit) { renaming = false }.frame(width: 180).padding(12)
            }
        }
    }

    @ViewBuilder private func choices(for ids: Set<MeetingEntry.ID>) -> some View {
        let known = info.distinctPeople
        ForEach(known) { other in
            choice(other.label, selected: other.id == entry.person, .assign(ids, to: other.id))
        }
        choice(info.othersLabel, selected: !known.contains { $0.id == entry.person }, .assign(ids, to: nil))
        Divider()
        Button(L("Neue Person")) { edit(.assignToNewPerson(ids)) }
    }

    /// Ein Häkchen wie in jedem Auswahlmenü.
    private func choice(_ name: String, selected: Bool, _ change: PeopleChange) -> some View {
        Toggle(name, isOn: Binding(get: { selected }, set: { _ in if !selected { edit(change) } }))
    }
}

/// „Ist dieselbe Person wie …“: legt zwei Personen zusammen. Fehlt, solange es nur eine gibt.
private struct MergeMenu: View {
    let person: MeetingPerson
    let info: MeetingInfo
    let edit: PeopleEdit

    var body: some View {
        let others = (info.people ?? []).filter { $0.id != person.id }
        if !others.isEmpty {
            Menu(L("%@ zusammenlegen mit", info.name(of: person.id))) {
                ForEach(others) { other in
                    Button(other.label) { edit(.merge(person.id, into: other.id)) }
                }
            }
        }
    }
}

/// Ein Name zum Überschreiben. Return und Verlassen übernehmen ihn, Esc nicht.
private struct RenameField: View {
    let person: MeetingPerson.ID
    /// Der Name bisher und was dasteht, wenn es keinen gibt.
    let old: String, fallback: String
    let edit: PeopleEdit
    let done: () -> Void
    @State private var name: String
    @State private var finished = false
    @FocusState private var focused: Bool

    init(person: MeetingPerson, info: MeetingInfo, edit: @escaping PeopleEdit, done: @escaping () -> Void) {
        let alone = info.isAlone(person)
        self.person = person.id
        old = alone ? info.othersName : person.name
        fallback = alone ? L("Andere") : MeetingPerson(id: person.id).label
        self.edit = edit
        self.done = done
        _name = State(initialValue: old)
    }

    var body: some View {
        TextField(L("Name"), text: $name, prompt: Text(""))
            .textFieldStyle(.plain)
            .placeholder(fallback, when: name.isEmpty)
            .accessibilityLabel(L("Name"))
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(Theme.ink)
            .focused($focused)
            .onSubmit { finish(keeping: true) }
            .onExitCommand { finish(keeping: false) }
            .onAppear { focused = true }
            .onChange(of: focused) { if !focused { finish(keeping: true) } }
            .onDisappear { finish(keeping: true) }
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.focus).frame(height: 1).offset(y: 3) }
    }

    private func finish(keeping: Bool) {
        guard !finished else { return }
        finished = true
        if keeping, name.trimmingCharacters(in: .whitespacesAndNewlines) != old {
            edit(.rename(person, name))
        }
        done()
    }
}

/// Alle Personen eines Protokolls in einer Zeile. Ein Klick auf den Namen ändert ihn überall, das Menü daneben legt
/// zwei zusammen. Fehlt, solange nur eine Stimme zu hören ist.
struct PeopleBar: View {
    let info: MeetingInfo
    let edit: PeopleEdit
    /// Nimmt die letzte Änderung zurück; nil, wenn es keine gibt. Was über die Stimmen bekannt war, ist längst vergessen –
    /// zwei versehentlich zusammengelegte Personen bekäme sonst niemand mehr auseinander.
    let undo: (() -> Void)?
    @State private var renaming: MeetingPerson.ID?

    var body: some View {
        let people = info.distinctPeople
        if !people.isEmpty || undo != nil {
            HStack(alignment: .top, spacing: 14) {
                Text(L("Personen")).font(.detail).foregroundStyle(Theme.quiet).frame(height: 26).accessibilityHidden(true)
                FlowLayout(spacing: 6) {
                    ForEach(people) { person in
                        if renaming == person.id {
                            RenameField(person: person, info: info, edit: edit) { renaming = nil }
                                .frame(width: max(speakerNameWidth(person.label) + 12, 110), height: 26)
                                .padding(.horizontal, 10)
                        } else {
                            PersonName(person: person, info: info, edit: edit) { renaming = person.id }
                        }
                    }
                    if let undo {
                        Button(L("Rückgängig"), action: undo).buttonStyle(.pill(.plain)).frame(height: 26)
                    }
                }
            }
            .padding(.bottom, 12)
        }
    }
}

private struct PersonName: View {
    let person: MeetingPerson
    let info: MeetingInfo
    let edit: PeopleEdit
    let rename: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 2) {
            Button(action: rename) {
                HStack(spacing: 5) {
                    Text(person.label).font(.system(size: 12.5, weight: .semibold)).lineLimit(1).foregroundStyle(Theme.ink)
                    Image(systemName: "pencil").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.quiet)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L("Im ganzen Protokoll umbenennen"))
            .accessibilityLabel(L("%@ umbenennen …", person.label))
            if (info.people?.count ?? 0) > 1 {
                Menu {
                    MergeMenu(person: person, info: info, edit: edit)
                } label: {
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.quiet)
                        .frame(width: 18, height: 26).contentShape(Rectangle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .help(L("%@ zusammenlegen mit", person.label))
                .accessibilityLabel(L("%@ zusammenlegen mit", person.label))
            }
        }
        .fixedSize()
        .padding(.leading, 10)
        .padding(.trailing, (info.people?.count ?? 0) > 1 ? 4 : 10)
        .frame(height: 26)
        .background(hovering ? Theme.selection : Theme.well, in: Capsule())
        .onHover { hovering = $0 }
    }
}
