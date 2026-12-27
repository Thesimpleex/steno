import Foundation

/// Was man an den Personen eines Protokolls ändern kann – im laufenden Meeting und beim Nachlesen dasselbe.
enum PeopleChange {
    case rename(MeetingPerson.ID, String)
    /// nil heißt „Andere“.
    case assign(Set<MeetingEntry.ID>, to: MeetingPerson.ID?)
    case assignToNewPerson(Set<MeetingEntry.ID>)
    case merge(MeetingPerson.ID, into: MeetingPerson.ID)
}

extension MeetingFile {
    mutating func apply(_ change: PeopleChange) {
        switch change {
        case .rename(let person, let name): rename(person, to: name)
        case .assign(let ids, let person): assign(ids, to: person)
        case .assignToNewPerson(let ids): assignToNewPerson(ids)
        case .merge(let person, let other): merge(person, into: other)
        }
    }

    /// Gilt überall im Protokoll, denn die Einträge tragen nur die Nummer.
    mutating func rename(_ person: Int, to name: String) {
        guard let index = info.people?.firstIndex(where: { $0.id == person }), let known = info.people?[index] else { return }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if info.isAlone(known) { info.othersName = name } else { info.people?[index].name = name }
    }

    /// Gibt Abschnitte einer anderen Person; nil heißt „Andere“. Wer danach nichts mehr sagt, fällt weg.
    mutating func assign(_ ids: Set<MeetingEntry.ID>, to person: Int?) {
        for index in entries.indices where ids.contains(entries[index].id) && entries[index].isFromOthers {
            entries[index].person = person
        }
        dropSilentPeople()
    }

    /// Für Abschnitte, die niemandem auf der Liste gehören.
    @discardableResult
    mutating func assignToNewPerson(_ ids: Set<MeetingEntry.ID>) -> Int {
        let owners = Set(entries.filter { ids.contains($0.id) }.compactMap(\.person))
        let person: Int
        if let owner = owners.first, owners.count == 1, !entries.contains(where: { $0.person == owner && !ids.contains($0.id) }) {
            person = owner  // Sie sagt sonst nichts – eine neue Nummer nähme ihr nur den Namen.
        } else {
            person = info.addPerson()
        }
        assign(ids, to: person)
        // Allein hieße sie wie alle Anderen. Hier hat aber jemand ausdrücklich gesagt, dass sie es nicht ist.
        if let index = info.people?.firstIndex(where: { $0.id == person }), let known = info.people?[index], info.isAlone(known),
           entries.contains(where: { $0.isFromOthers && $0.person == nil }) {
            info.people?[index].isSeparate = true
        }
        return person
    }

    /// Zwei Nummern, ein Mensch: Alles von `person` gehört danach `other`. Dessen Name gilt; hat er keinen, der andere.
    mutating func merge(_ person: Int, into other: Int) {
        guard person != other, let gone = info.people?.first(where: { $0.id == person }),
              let index = info.people?.firstIndex(where: { $0.id == other }) else { return }
        if info.people?[index].name.isEmpty == true { info.people?[index].name = gone.name }
        assign(Set(entries.filter { $0.person == person }.map(\.id)), to: other)
    }

    mutating func remove(_ id: MeetingEntry.ID) {
        entries.removeAll { $0.id == id }
        dropSilentPeople()
    }

    fileprivate mutating func dropSilentPeople() {
        let speaking = Set(entries.compactMap(\.person))
        info.people?.removeAll { !speaking.contains($0.id) }
    }
}

extension MeetingInfo {
    /// Die nächste Nummer. Kommt zur einzigen Stimme eine zweite dazu, gehört der Name der Anderen der ersten – außer dem
    /// Wort „Aufnahme“, das ist kein Name.
    mutating func addPerson() -> Int {
        if let only = people?.first, isAlone(only), othersName != L("Aufnahme") {
            people?[0].name = othersName
            othersName = ""
        }
        let number = (people?.map(\.id).max() ?? 0) + 1
        people = (people ?? []) + [MeetingPerson(id: number)]
        return number
    }
}

/// Welche Stimme zu welcher Person im Protokoll gehört. Kennt nur die laufenden Nummern der Stimmen, nichts über ihren Klang,
/// und lebt nur, solange aufgenommen oder umgewandelt wird.
struct VoiceRoster {
    private var people: [Int: MeetingPerson.ID] = [:]
    /// Wessen Stimme in welchem Abschnitt zu hören war – egal, wem er inzwischen gehört.
    private var voices: [MeetingEntry.ID: Int] = [:]

    /// Eine Stimme bekommt ihre Nummer mit ihrem ersten Satz. nil bleibt nil: Das war nicht sicher zu hören.
    mutating func person(for voice: Int?, in info: inout MeetingInfo) -> MeetingPerson.ID? {
        guard let voice else { return nil }
        if let known = people[voice] { return known }
        let person = info.addPerson()
        people[voice] = person
        return person
    }

    mutating func note(_ voice: Int?, in entry: MeetingEntry.ID) { voices[entry] = voice }

    /// Nach dem Zusammenlegen gehört auch der nächste Satz einer Stimme zur anderen Person. Sonst folgt sie keiner Änderung:
    /// Wer einen einzelnen Satz umhängt, sagt damit nichts über die übrigen.
    mutating func apply(_ change: PeopleChange, to file: inout MeetingFile) {
        if case .merge(let person, let other) = change {
            for (voice, owner) in people where owner == person { people[voice] = other }
        }
        file.apply(change)
        forgetSilentPeople(file.info)
    }

    mutating func remove(_ id: MeetingEntry.ID, from file: inout MeetingFile) {
        file.remove(id)
        forgetSilentPeople(file.info)
    }

    /// Zurück zu den Personen von `old`. Was seitdem gesagt wurde, bleibt und gehört, wem es ohne die Änderung gehört hätte.
    mutating func restore(_ before: VoiceRoster, _ old: MeetingFile, in file: inout MeetingFile) {
        people = before.people
        file.info.people = old.info.people
        file.info.othersName = old.info.othersName
        let owners = Dictionary(old.entries.map { ($0.id, $0.person) }, uniquingKeysWith: { first, _ in first })
        for index in file.entries.indices where file.entries[index].isFromOthers {
            let id = file.entries[index].id
            file.entries[index].person = owners[id] ?? person(for: voices[id], in: &file.info)
        }
        file.dropSilentPeople()
        forgetSilentPeople(file.info)
    }

    /// Wer wegfällt, gibt seine Nummer frei. Seine Stimme darf nicht bei dem landen, der sie als Nächster bekommt.
    private mutating func forgetSilentPeople(_ info: MeetingInfo) {
        people = people.filter { voice in info.people?.contains { $0.id == voice.value } == true }
    }
}

extension MeetingEntry {
    var isFromOthers: Bool {
        if case .speech(.others, _) = kind { return true }
        return false
    }
}
