import Foundation

/// Text, der schon während der Aufnahme sichtbar ist.
struct LiveText: Equatable {
    var confirmed = ""  // ändert sich nicht mehr
    var tentative = ""  // kann sich noch ändern
    var isEmpty: Bool { confirmed.isEmpty && tentative.isEmpty }
}
