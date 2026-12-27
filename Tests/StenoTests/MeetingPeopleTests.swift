import XCTest
@testable import Steno

/// Personen im Protokoll: umbenennen, umhängen, zusammenlegen – und dass ältere Meetings davon nichts merken.
final class MeetingPeopleTests: XCTestCase {
    /// Du, 1, 2, 1, unsicher.
    private var file = MeetingFile(info: MeetingInfo(title: "Runde", startedAt: Date(timeIntervalSince1970: 0), sources: .systemAudio,
                                                     people: [MeetingPerson(id: 1), MeetingPerson(id: 2)]),
                                   entries: [
                                       MeetingEntry(offset: 0, kind: .speech(.you, "Guten Morgen.")),
                                       MeetingEntry(offset: 5, kind: .speech(.others, "Hallo."), person: 1),
                                       MeetingEntry(offset: 9, kind: .speech(.others, "Moin."), person: 2),
                                       MeetingEntry(offset: 14, kind: .speech(.others, "Fangen wir an?"), person: 1),
                                       MeetingEntry(offset: 20, kind: .speech(.others, "Mhm.")),
                                   ])

    private var names: [String] { file.entries.map(file.info.speakerName(of:)) }
    private func ids(_ indices: Int...) -> Set<MeetingEntry.ID> { Set(indices.map { file.entries[$0].id }) }

    func testNamesComeFromNumbersAndUncertainStaysOthers() {
        XCTAssertEqual(names, [L("Du"), L("Person %lld", 1), L("Person %lld", 2), L("Person %lld", 1), L("Andere")])
    }

    func testRenamingAppliesEverywhere() {
        file.rename(1, to: "  Anna ")
        XCTAssertEqual(names, [L("Du"), "Anna", L("Person %lld", 2), "Anna", L("Andere")])
        file.rename(1, to: " ")
        XCTAssertEqual(names[1], L("Person %lld", 1), "ohne Namen wieder die Nummer")
        let before = file
        file.rename(7, to: "Niemand")
        XCTAssertEqual(file, before)
    }

    func testReassigningChangesOnlyTheChosenEntries() {
        file.assign(ids(0, 3), to: 2)
        XCTAssertEqual(file.entries.map(\.person), [nil, 1, 2, 2, nil], "das eigene Mikrofon bleibt „Du“")
        file.assign(ids(1), to: nil)
        XCTAssertEqual(file.entries.map(\.person), [nil, nil, 2, 2, nil])
        XCTAssertEqual(file.info.people?.map(\.id), [2], "wer nichts mehr sagt, fällt weg")
        XCTAssertEqual(file.assignToNewPerson(ids(4)), 3)
        XCTAssertEqual(file.entries[4].person, 3)
    }

    func testMergingKeepsTheNameThereIs() {
        file.rename(2, to: "Ben")
        file.merge(2, into: 1)
        XCTAssertEqual(names, [L("Du"), "Ben", "Ben", "Ben", L("Andere")])
        XCTAssertEqual(file.info.people, [MeetingPerson(id: 1, name: "Ben")])
        let before = file
        file.merge(1, into: 1)
        file.merge(1, into: 5)
        XCTAssertEqual(file, before)
    }

    /// Im Gespräch zu zweit sagt eine Nummer nichts: Es bleibt bei „Andere“ oder dem Namen, den man eingetragen hat.
    func testASingleVoiceIsJustTheOthers() {
        file.assign(ids(2), to: 1)
        XCTAssertEqual(Set(names.dropFirst()), [L("Andere")])
        XCTAssertEqual(file.info.distinctPeople, [])
        file.rename(1, to: "Herr Meier")
        XCTAssertEqual(Set(names.dropFirst()), ["Herr Meier"], "auch die unsicheren Stellen")

        XCTAssertEqual(file.assignToNewPerson(ids(3)), 2)
        XCTAssertEqual(names, [L("Du"), "Herr Meier", "Herr Meier", L("Person %lld", 2), L("Andere")])
        XCTAssertEqual(file.info.othersName, "")
    }

    func testAVoiceKeepsItsPerson() {
        var info = MeetingInfo(title: "", startedAt: .now, sources: [], people: [])
        var roster = VoiceRoster()
        XCTAssertNil(roster.person(for: nil, in: &info))
        XCTAssertEqual([3, 0, 3, 5].map { roster.person(for: $0, in: &info) }, [1, 2, 1, 3], "nummeriert, wie sie zu Wort kommen")

        var file = MeetingFile(info: info, entries: (1...3).map { MeetingEntry(offset: Double($0), kind: .speech(.others, "\($0)"), person: $0) })
        roster.apply(.merge(3, into: 2), to: &file)
        XCTAssertEqual(roster.person(for: 5, in: &file.info), 2, "wer zusammengelegt ist, bleibt es")
        roster.apply(.assign([file.entries[0].id], to: 2), to: &file)
        XCTAssertEqual(roster.person(for: 3, in: &file.info), 3, "ein umgehängter Satz sagt nichts über die Stimme")
    }

    func testANewPersonForEverythingSomeoneSaidKeepsTheName() {
        file.assign(ids(2, 4), to: 1)
        file.rename(1, to: "Herr Meier")
        file.assignToNewPerson(ids(1, 2, 3, 4))
        XCTAssertEqual(Set(names.dropFirst()), ["Herr Meier"])
    }

    func testANewPersonAmongUncertainOnesShowsUp() {
        file.assign(ids(1, 2, 3, 4), to: nil)
        XCTAssertEqual(file.info.people, [])
        file.assignToNewPerson(ids(2))
        XCTAssertEqual(names.dropFirst(), [L("Andere"), L("Person %lld", 1), L("Andere"), L("Andere")])
        XCTAssertEqual(file.info.people?.map(\.name), [""], "eine Nummer ist kein Name")
    }

    func testTheWordRecordingIsNoName() {
        file.assign(ids(2), to: 1)
        file.info.othersName = L("Aufnahme")
        file.assignToNewPerson(ids(3))
        XCTAssertEqual(names[1...3], [L("Person %lld", 1), L("Person %lld", 1), L("Person %lld", 2)])
    }

    /// Die Nummer eines Weggefallenen bekommt der Nächste – aber nicht dessen Stimme dazu.
    func testAVoiceNeverSlipsToSomeoneElse() {
        for removing in [false, true] {
            var talk = Talk()
            [0, 1, 2, 1].forEach { talk.say($0) }
            let last = talk.file.entries[2].id
            if removing { talk.roster.remove(last, from: &talk.file) } else { talk.edit(.assign([last], to: 1)) }
            talk.edit(.assignToNewPerson([talk.file.entries[1].id]))
            talk.edit(.rename(3, "Zoe"))
            talk.say(2)
            XCTAssertEqual(talk.file.info.speakerName(of: talk.file.entries.last!), L("Person %lld", 4))
        }
    }

    func testUndoGivesTheNameBack() {
        var talk = Talk()
        talk.say(0)
        talk.say(0)
        talk.edit(.rename(1, "Herr Meier"))
        let before = talk
        talk.edit(.assignToNewPerson([talk.file.entries[0].id]))
        talk.undo(to: before)
        XCTAssertEqual(talk.file, before.file)
        talk = before
        talk.edit(.assignToNewPerson([talk.file.entries[0].id]))
        talk.say(5)
        talk.undo(to: before)
        XCTAssertEqual(talk.file.entries.map(talk.file.info.speakerName(of:)), ["Herr Meier", "Herr Meier", L("Person %lld", 2)])
    }

    /// Nach „Rückgängig“ steht alles da, als hätte es die Änderung nie gegeben – auch, was dazwischen gesagt wurde.
    func testUndoIsAsIfNothingHadHappened() {
        var dice = Dice(seed: 7)
        for round in 0..<3_000 {
            var talk = Talk()
            for _ in 0..<Int.random(in: 1...6, using: &dice) { talk.say([nil, 0, 1, 2, 3].randomElement(using: &dice)!) }
            for _ in 0..<Int.random(in: 0...4, using: &dice) { talk.edit(talk.anyChange(&dice)) }
            let before = talk
            var untouched = talk
            talk.edit(talk.anyChange(&dice))
            for _ in 0..<Int.random(in: 0...4, using: &dice) {
                let voice = [nil, 0, 1, 2, 3, 4].randomElement(using: &dice)!, id = UUID()
                talk.say(voice, id)
                untouched.say(voice, id)
            }
            talk.undo(to: before)
            XCTAssertEqual(talk.file, untouched.file, "Runde \(round)")
            let next = UUID()
            talk.say(2, next)
            untouched.say(2, next)
            XCTAssertEqual(talk.file, untouched.file, "Runde \(round), der nächste Satz")
            let numbers = talk.file.info.people!.map(\.id)
            XCTAssertEqual(Set(numbers), Set(talk.file.entries.compactMap(\.person)))
            XCTAssertEqual(Set(numbers).count, numbers.count)
        }
    }

    func testOlderMeetingsReadAndLookAsBefore() throws {
        let json = """
        {"info":{"title":"Alt","startedAt":0,"duration":60,"participants":"","othersName":"","sources":3},
         "entries":[{"id":"\(UUID().uuidString)","offset":3,"kind":{"speech":{"_0":"others","_1":"Hallo."}}}]}
        """
        let old = try JSONDecoder().decode(MeetingFile.self, from: Data(json.utf8))
        XCTAssertNil(old.info.people)
        XCTAssertEqual(old.info.speakerName(of: old.entries[0]), L("Andere"))
        let written = String(decoding: try JSONEncoder().encode(old), as: UTF8.self)
        XCTAssertFalse(written.contains("people") || written.contains("person"), "ohne Unterscheidung kommt nichts dazu")
    }

    func testMarkdownNamesEveryPerson() {
        file.rename(2, to: "Ben")
        let text = MeetingMarkdown.render(file)
        for name in [L("Person %lld", 1), "Ben", L("Andere"), L("Du")] { XCTAssertTrue(text.contains(" \(name):**"), name) }
        let saved = String(decoding: try! JSONEncoder().encode(file), as: UTF8.self)
        XCTAssertTrue(saved.contains("\"people\":[{"))
    }
}

/// Ein Gespräch, wie es die Sitzung mitschreibt, nur ohne Ton.
private struct Talk {
    var file = MeetingFile(info: MeetingInfo(title: "", startedAt: Date(timeIntervalSince1970: 0), sources: [], people: []), entries: [])
    var roster = VoiceRoster()

    mutating func say(_ voice: Int?, _ id: UUID = UUID()) {
        let person = roster.person(for: voice, in: &file.info)
        file.entries.append(MeetingEntry(id: id, offset: Double(file.entries.count), kind: .speech(.others, "Satz"), person: person))
        roster.note(voice, in: id)
    }

    mutating func edit(_ change: PeopleChange) { roster.apply(change, to: &file) }
    mutating func undo(to before: Talk) { roster.restore(before.roster, before.file, in: &file) }

    func anyChange(_ dice: inout Dice) -> PeopleChange {
        let people = file.info.people!.map(\.id), some = people.randomElement(using: &dice), other = people.randomElement(using: &dice)
        let ids = Set(file.entries.map(\.id).filter { _ in Bool.random(using: &dice) })
        switch Int.random(in: 0..<4, using: &dice) {
        case 0: return .assign(ids, to: some)
        case 1: return .assignToNewPerson(ids)
        case 2: return some.map { .merge($0, into: other!) } ?? .assign(ids, to: nil)
        default: return some.map { .rename($0, ["Anna", "Ben", ""].randomElement(using: &dice)!) } ?? .assign(ids, to: nil)
        }
    }
}

/// Zufall, der bei jedem Lauf derselbe ist.
private struct Dice: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
