import Foundation

/// Wer spricht: du selbst (Mikrofon) oder die anderen Teilnehmer (Ton des Macs).
enum Speaker: String, Codable {
    case you, others
}

/// Ein Eintrag der Zeitleiste. `offset` sind Sekunden seit Beginn der Aufnahme.
struct MeetingEntry: Identifiable, Codable, Equatable {
    enum Kind: Codable, Equatable {
        case speech(Speaker, String)
        case note(String)
        case task(String)
        /// Eine Stelle, die man später wiederfinden will – ohne Text.
        case mark
        /// Dateiname im Bilderordner des Meetings.
        case image(String)
    }

    var id = UUID()
    var offset: TimeInterval
    var kind: Kind
    /// Wer von den Anderen spricht, siehe `MeetingInfo.people`. nil: Das ist unsicher oder wurde nie unterschieden.
    var person: Int?
}

/// Jemand, den Steno an der Stimme von den übrigen Anderen unterschieden hat. Gespeichert werden nur Nummer und Name,
/// nie etwas über die Stimme selbst.
struct MeetingPerson: Codable, Equatable, Identifiable {
    /// 1, 2, 3 … in der Reihenfolge, in der sie zum ersten Mal sprechen.
    var id: Int
    /// Leer heißt „Person 2“.
    var name = ""
    /// Jemand hat sie ausdrücklich von den Übrigen getrennt: Dann behält sie ihre Nummer, auch wenn sie die einzige ist.
    var isSeparate: Bool?

    var label: String { name.isEmpty ? L("Person %lld", id) : name }
}

struct MeetingSources: OptionSet, Codable {
    let rawValue: Int
    static let microphone = MeetingSources(rawValue: 1)
    static let systemAudio = MeetingSources(rawValue: 2)
}

struct MeetingInfo: Codable, Equatable {
    var title: String
    var startedAt: Date
    /// Sekunden. Solange das Meeting läuft, die Dauer beim letzten Speichern.
    var duration: TimeInterval = 0
    var participants = ""
    /// Wie „Andere“ im Protokoll heißen, etwa „Herr Meier“. Leer heißt: „Andere“.
    var othersName = ""
    var sources: MeetingSources
    /// Die Personen unter den Anderen. Leer: Es war nur eine Stimme zu erkennen. nil: Hier wurde niemand unterschieden, wie in
    /// allen älteren Meetings.
    var people: [MeetingPerson]?

    var othersLabel: String { othersName.isEmpty ? L("Andere") : othersName }

    /// Wie diese Person im Protokoll heißt; nil und Nummern, die es nicht (mehr) gibt, sind „Andere“.
    func name(of person: Int?) -> String {
        guard let person, let known = people?.first(where: { $0.id == person }), !isAlone(known) else { return othersLabel }
        return known.label
    }

    /// Alle, die im Protokoll einen eigenen Namen tragen.
    var distinctPeople: [MeetingPerson] { (people ?? []).filter { !isAlone($0) } }

    /// Nur eine Stimme, und sie hat keinen eigenen Namen: Dann heißt sie wie alle Anderen, eine Nummer sagte nichts.
    func isAlone(_ person: MeetingPerson) -> Bool {
        people == [person] && person.name.isEmpty && person.isSeparate != true
    }

    /// Der Name vor dem Gesagten; leer bei Notizen, Bildern und allem, was niemand sagt.
    func speakerName(of entry: MeetingEntry) -> String {
        switch entry.kind {
        case .speech(.you, _): return L("Du")
        case .speech(.others, _): return name(of: entry.person)
        case .note, .task, .mark, .image: return ""
        }
    }
}

/// Inhalt von meeting.json. Maßgeblich ist diese Datei; Protokoll.md wird aus ihr gebaut.
struct MeetingFile: Codable, Equatable {
    var info: MeetingInfo
    var entries: [MeetingEntry]
    /// nil, solange es keine gibt – auch in Dateien von früher.
    var summary: MeetingSummary?

    static let fileName = "meeting.json"
    static let markdownName = "Protokoll.md"
    static let imageFolder = "bilder"
}

/// Pegel 0…1 für die Anzeige.
struct MeetingLevels: Equatable {
    var you: Float = 0
    var others: Float = 0
}

enum MeetingError: LocalizedError {
    case noModel, alreadyRunning, noSource
    case microphoneDenied, systemAudioDenied
    /// Die Quelle startet nicht, und an der Freigabe liegt es nicht. Der Fehler von Core Audio sagt dem Nutzer nichts.
    case unavailable(Speaker)
    case folderUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .noModel: return L("Es ist noch kein Sprachmodell geladen.")
        case .alreadyRunning: return L("Es läuft schon ein Meeting.")
        case .noSource: return L("Mikrofon oder Mac-Ton muss eingeschaltet sein.")
        case .microphoneDenied: return L("Kein Mikrofonzugriff – bitte in den Systemeinstellungen erlauben.")
        case .systemAudioDenied: return L("Keine Freigabe für den Mac-Ton – in den Systemeinstellungen unter „Bildschirm- & Systemaudioaufnahme“ erlauben.")
        case .unavailable(let speaker):
            return speaker == .you ? L("Das Mikrofon lässt sich nicht starten.") : L("Der Mac-Ton lässt sich nicht aufnehmen.")
        case .folderUnavailable(let name): return L("Der Ordner „%@“ lässt sich nicht beschreiben.", name)
        }
    }
}
