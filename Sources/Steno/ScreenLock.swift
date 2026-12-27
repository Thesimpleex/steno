import CoreGraphics

/// Ob der Sperrbildschirm zu sehen ist. Fehlen die Angaben, gilt der Mac als offen – sonst würde Steno womöglich nie
/// wieder einfügen.
enum ScreenLock {
    static var isLocked: Bool { isLocked(session) }
    /// Gesperrt, oder ein anderer Benutzer ist vorn. Nur nach einer solchen Meldung fragen: Wer sich per Bildschirmfreigabe
    /// an einem eigenen Bildschirm anmeldet, gilt nie als vorn und will trotzdem diktieren.
    static var isAway: Bool { isAway(session) }

    static func isLocked(_ session: [String: Any]?) -> Bool {
        session?["CGSSessionScreenIsLocked"] as? Bool ?? false  // nicht dokumentiert, deshalb nie die einzige Absicherung
    }

    static func isAway(_ session: [String: Any]?) -> Bool {
        isLocked(session) || !(session?[kCGSessionOnConsoleKey as String] as? Bool ?? true)
    }

    private static var session: [String: Any]? { CGSessionCopyCurrentDictionary() as? [String: Any] }
}
