import AppKit

/// „Zuletzt diktiert“ in der Menüleiste: Klick fügt ein, mit gedrückter ⌥ wird daraus „Kopieren“.
enum RecentDictations {
    /// Leer, wenn es nichts zu zeigen gibt – dann entfällt der ganze Abschnitt.
    static func items(_ entries: [HistoryEntry], target: AnyObject, insert: Selector, copy: Selector) -> [NSMenuItem] {
        guard !entries.isEmpty else { return [] }
        return [.sectionHeader(title: L("Zuletzt diktiert – Klick fügt ein, ⌥-Klick kopiert"))] + entries.flatMap { entry in
            let title = preview(entry.text)
            let paste = NSMenuItem(title: title, action: insert, keyEquivalent: "")
            paste.keyEquivalentModifierMask = []
            // macOS zeigt diesen Eintrag anstelle des vorigen, solange ⌥ gedrückt ist.
            let alternate = NSMenuItem(title: L("Kopieren: %@", title), action: copy, keyEquivalent: "")
            alternate.keyEquivalentModifierMask = .option
            alternate.isAlternate = true
            for item in [paste, alternate] {
                item.target = target
                item.representedObject = entry.text
            }
            return [paste, alternate]
        }
    }

    /// Der Anfang des Textes in einer Zeile, möglichst am Wortende gekürzt.
    static func preview(_ text: String, limit: Int = 48) -> String {
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard line.count > limit else { return line }
        let start = line.prefix(limit)
        // Ein sehr langes Wort (eine Adresse) wird mittendrin gekürzt, sonst bliebe kaum etwas übrig.
        let end = start.lastIndex(of: " ").flatMap { start.distance(from: start.startIndex, to: $0) > limit / 2 ? $0 : nil }
        return start[..<(end ?? start.endIndex)] + " …"
    }
}
