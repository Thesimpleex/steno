import AppKit
import ApplicationServices

/// Text, der schon in einem Textfeld steht: lesen, was markiert ist, es ersetzen und das wieder zurücknehmen.
///
/// Geschrieben wird nur in das Feld, aus dem gelesen wurde, und nur, wenn dort noch genau das steht, was gelesen wurde.
/// Alles beginnt und antwortet auf dem Hauptthread; fremde Apps werden im Hintergrund gefragt.
enum FieldText {
    /// Ein Textfeld, das sich wiedererkennen lässt.
    enum Field {
        case other(AXUIElement)
        /// Ein Feld in Steno selbst. Abfragen über die Bedienungshilfen würden dort den Hauptthread blockieren.
        case own(NSTextView)
    }

    /// Wo gerade geschrieben wird.
    struct Place {
        var app: NSRunningApplication
        /// nil: Die App verrät ihr aktives Feld nicht.
        var field: Field?
        /// Lässt sich dort etwas ersetzen? Sonst wird das Ergebnis nur gezeigt.
        var isEditable = false

        var target: TextInsertion.Target { TextInsertion.Target(canType: true, app: app) }
    }

    struct Selection {
        var place: Place
        var text: String
        /// nil: Die Markierung kam über ⌘C, wo sie steht, ist unbekannt.
        var range: NSRange?
        /// Wann gelesen wurde, als Systemlaufzeit.
        var readAt = ProcessInfo.processInfo.systemUptime
    }

    enum Found {
        case selection(Selection)
        /// Ob etwas markiert ist, verrät erst ein ⌘C – das geht aber nicht, solange noch eine Taste gehalten wird.
        case unclear(Place)
        case nothing
        /// Passwortfeld oder sichere Tastatureingabe.
        case secure
    }

    // MARK: Was ist markiert?

    static func find(then done: @escaping (Found) -> Void) {
        guard TextInsertion.system.mayType() else { return done(.secure) }
        if let view = TextInsertion.ownField {
            let place = Place(app: .current, field: .own(view), isEditable: true)
            guard let range = place.field?.selection, let text = place.field?.string(in: range), !isBlank(text) else { return done(.nothing) }
            return done(.selection(Selection(place: place, text: text, range: range)))
        }
        guard let app = NSWorkspace.shared.frontmostApplication, app != .current else { return done(.nothing) }
        TextInsertion.queue.async {
            let found = find(in: app)
            DispatchQueue.main.async { done(TextInsertion.system.mayType() ? found : .secure) }
        }
    }

    private static func find(in app: NSRunningApplication) -> Found {
        let element: AXUIElement
        switch TextInsertion.focus(in: app) {
        case .field(let focused): element = focused
        // Manche Editoren melden kein Feld. Woanders heißt das: Es ist nichts zum Schreiben offen.
        case .nothing: return TextInsertion.isTypingApp(app) ? .unclear(Place(app: app)) : .nothing
        case .unknown: return .unclear(Place(app: app))
        }
        let traits = Traits(element, in: app)
        guard !traits.isSecure else { return .secure }
        let field = Field.other(element)
        let place = Place(app: app, field: field, isEditable: traits.isEditable)
        if let range = field.selection, range.length > 0, let text = field.selectedText ?? field.string(in: range), !isBlank(text) {
            return .selection(Selection(place: place, text: text, range: range))
        }
        if let text = field.selectedText, !isBlank(text) { return .selection(Selection(place: place, text: text)) }
        if traits.knowsItsSelection, field.selection != nil { return .nothing }
        return traits.mayHoldText ? .unclear(place) : .nothing
    }

    /// Nach dem Loslassen der Taste: die Markierung über ⌘C holen.
    static func copySelection(in place: Place, then done: @escaping (Selection?) -> Void) {
        let started = ProcessInfo.processInfo.systemUptime
        isFocused(place) { focused in
            guard focused else { return done(nil) }
            TextInsertion.copySelection(in: place.target) { text in done(text.map { Selection(place: place, text: $0, readAt: started) }) }
        }
    }

    private static func isBlank(_ text: String) -> Bool { !text.contains { !$0.isWhitespace } }

    /// Was sich über ein fremdes Feld sagen lässt.
    struct Traits: Equatable {
        var role = ""
        var isSecure = false
        var isTerminal = false
        /// Der Inhalt lässt sich ändern.
        var isSettable = false
        /// Ein Eingabefeld auf einer Webseite. Manche Editoren dort führen ihre Markierung selbst, etwa Google Docs.
        var isWeb = false
        var isTypingApp = false
        var characters = 0

        private static let textRoles: Set = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]

        var isEditable: Bool { !isSecure && !isTerminal && (Self.textRoles.contains(role) || isSettable) }
        /// Ein gewöhnliches Textfeld sagt zuverlässig, dass nichts markiert ist.
        var knowsItsSelection: Bool { Self.textRoles.contains(role) && !isTypingApp && !isTerminal && (!isWeb || characters > 1) }
        /// Listen, Knöpfe und dergleichen nicht: ⌘C würde dort Dateien oder Nachrichten kopieren.
        var mayHoldText: Bool { Self.textRoles.contains(role) || isSettable || isTypingApp || ["AXWebArea", "AXGroup", "AXStaticText"].contains(role) }
    }

    // MARK: Ersetzen

    enum Outcome {
        case replaced(Replacement)
        /// Die Markierung ist nicht mehr da, wo sie war. Es wurde nichts verändert.
        case moved
    }

    /// Was eingesetzt wurde – genug, um es wieder zurückzunehmen.
    struct Replacement {
        var place: Place
        var original: String
        var text: String
        /// Wo der neue Text steht; nil, wenn die App das nicht verrät.
        var range: NSRange?
    }

    /// `isWanted`: wird direkt vor dem Einsetzen noch einmal gefragt – vielleicht wurde inzwischen abgebrochen.
    static func replace(_ selection: Selection, with text: String, isWanted: @escaping () -> Bool = { true },
                        then done: @escaping (Outcome) -> Void) {
        guard selection.place.isEditable, selection.place.field != nil else { return done(.moved) }
        let started = ProcessInfo.processInfo.systemUptime
        let isWanted = { isWanted() && HotKeyMonitor.lastInput < started }  // wer inzwischen tippt oder klickt, ist woanders
        if selection.range == nil {
            // Dasselbe Wort kann im Feld öfter stehen. Nach einem Klick oder Tastendruck ist unklar, welches jetzt markiert ist.
            guard HotKeyMonitor.lastInput < selection.readAt else { return done(.moved) }
            // Noch einmal kopieren: Nur wenn dasselbe herauskommt, ist es noch dieselbe Markierung.
            return copySelection(in: selection.place) { now in
                guard now?.text == selection.text else { return done(.moved) }
                insert(text, over: selection, isWanted: isWanted, then: done)
            }
        }
        insert(text, over: selection, isWanted: isWanted, then: done)
    }

    private static func insert(_ text: String, over selection: Selection, isWanted: @escaping () -> Bool, then done: @escaping (Outcome) -> Void) {
        let confirm: TextInsertion.Confirmation = { answer in isStillThere(selection) { answer($0 && isWanted()) } }
        TextInsertion.paste(text, into: selection.place.target, confirm: confirm, missed: { done(.moved) }) { _ in
            let range = selection.range.map { NSRange(location: $0.location, length: (text as NSString).length) }
            let replacement = Replacement(place: selection.place, original: selection.text, text: text, range: range)
            let replaced = { done(.replaced(replacement)) }
            guard text != selection.text else { return replaced() }
            guard selection.range != nil else {
                // Auch hier: Kommt über ⌘C noch einmal der alte Text, war das Feld schreibgeschützt.
                return DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    guard isWanted() else { return replaced() }
                    copySelection(in: selection.place) { $0?.text == selection.text ? done(.moved) : replaced() }
                }
            }
            // Ein Feld, das sich gar nicht ändern lässt, übergeht das ⌘V einfach: Dann ist noch dasselbe markiert. Langsame Apps
            // brauchen aber einen Moment.
            func check(_ waits: ArraySlice<Double>) {
                guard let wait = waits.first else { return done(.moved) }
                DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
                    isStillThere(selection) { there in
                        guard !there else { return check(waits.dropFirst()) }
                        replaced()
                        guard let range, let field = selection.place.field else { return }
                        ask(field, { field.string(in: range) == text }) { if $0 { TextInsertion.restoreSoon(after: text) } }
                    }
                }
            }
            check([0.3, 0.4, 0.8])
        }
    }

    /// Ist noch dasselbe markiert, und hat dasselbe Feld noch die Tastatur? Der Fokus kommt zuletzt: Er wechselt schneller.
    private static func isStillThere(_ selection: Selection, then done: @escaping (Bool) -> Void) {
        guard let range = selection.range, let field = selection.place.field else { return isFocused(selection.place, then: done) }
        ask(field, { field.holds(selection.text, selectedAt: range) }) { holds in
            if holds { isFocused(selection.place, then: done) } else { done(false) }
        }
    }

    private static func isFocused(_ place: Place, then done: @escaping (Bool) -> Void) {
        guard TextInsertion.hasKeyboard(place.target) else { return done(false) }
        switch place.field {
        case .own(let view): done(TextInsertion.ownField === view)
        case .other(let element):
            let app = place.app
            TextInsertion.queue.async {
                var same = false
                if case .field(let now) = TextInsertion.focus(in: app) {
                    same = CFEqual(now, element) && !TextInsertion.isPasswordField(now)
                }
                DispatchQueue.main.async { done(same && TextInsertion.hasKeyboard(place.target)) }
            }
        case nil: done(true)
        }
    }

    private static func ask<T>(_ field: Field, _ question: @escaping () -> T, then done: @escaping (T) -> Void) {
        if case .own = field { return done(question()) }
        TextInsertion.queue.async {
            let answer = question()
            DispatchQueue.main.async { done(answer) }
        }
    }

    // MARK: Zurücknehmen

    /// Setzt den alten Text wieder ein. false: Dort steht inzwischen etwas anderes, oder das Feld ist nicht mehr aktiv.
    static func putBack(_ replacement: Replacement, then done: @escaping (Bool) -> Void) {
        guard let range = replacement.range, let field = replacement.place.field else { return done(false) }
        select(range, holding: replacement.text, in: field, of: replacement.place) { selected in
            guard selected else { return done(false) }
            let selection = Selection(place: replacement.place, text: replacement.text, range: range)
            let started = ProcessInfo.processInfo.systemUptime
            insert(replacement.original, over: selection, isWanted: { HotKeyMonitor.lastInput < started }) { outcome in
                if case .replaced = outcome { return done(true) }
                unmark(selection)
                done(false)
            }
        }
    }

    /// Hebt eine Markierung von Steno wieder auf: Der nächste Tastendruck soll sie nicht überschreiben.
    private static func unmark(_ selection: Selection) {
        guard let range = selection.range, let field = selection.place.field else { return }
        ask(field, { field.unselect(range, holding: selection.text) }) { _ in }
    }

    /// Nimmt ein gerade eingefügtes Diktat zurück, bis auf den Anfang `kept`. Nur in dem Feld, in das es ging (`target`), und
    /// nur, wenn es dort noch direkt vor dem Cursor steht.
    static func takeBack(_ text: String, keeping kept: String, in target: TextInsertion.Target, then done: @escaping (Bool) -> Void) {
        // Im Terminal löscht die Rückschritttaste immer nur ein Zeichen, egal, was markiert ist.
        guard let app = target.app, let field = target.field, !TextInsertion.isTerminal(app), text.hasPrefix(kept), text != kept
        else { return done(false) }
        let place = Place(app: app, field: field, isEditable: true)
        let started = ProcessInfo.processInfo.systemUptime
        ask(field, { field.isEditable(in: app) ? field.tail(of: text, keeping: kept) : nil }) { tail in
            guard let tail else { return done(false) }
            select(tail.range, holding: tail.text, in: field, of: place) { selected in
                guard selected else { return done(false) }
                // Vom Markieren bis hierher kann schon wieder ein anderes Feld die Tastatur haben.
                let selection = Selection(place: place, text: tail.text, range: tail.range)
                isStillThere(selection) { there in
                    guard there, HotKeyMonitor.lastInput < started, TextInsertion.deleteSelection(in: place.target) else {
                        unmark(selection)
                        return done(false)
                    }
                    // Erst weitermachen, wenn die App gelöscht hat – danach wird vielleicht neuer Text eingefügt.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { done(true) }
                }
            }
        }
    }

    /// Markiert `range`, wenn dort `text` steht und das Feld noch die Tastatur hat. Klappt es nicht, steht der Cursor wie zuvor.
    private static func select(_ range: NSRange, holding text: String, in field: Field, of place: Place, then done: @escaping (Bool) -> Void) {
        isFocused(place) { focused in
            guard focused else { return done(false) }
            ask(field, { field.select(range, holding: text) }, then: done)
        }
    }
}

// MARK: - Ein Feld lesen und darin markieren

/// Für fremde Felder nur auf `TextInsertion.queue`, für eigene nur auf dem Hauptthread.
extension FieldText.Field {
    /// Positionen zählen wie bei NSString in UTF-16.
    var selection: NSRange? {
        switch self {
        case .own(let view): return view.selectedRange()
        case .other(let element):
            guard let value = TextInsertion.attribute(element, kAXSelectedTextRangeAttribute), CFGetTypeID(value) == AXValueGetTypeID()
            else { return nil }
            var range = CFRange()
            guard AXValueGetValue(value as! AXValue, .cfRange, &range), range.location >= 0, range.length >= 0 else { return nil }
            return NSRange(location: range.location, length: range.length)
        }
    }

    var selectedText: String? {
        switch self {
        case .own(let view): return string(in: view.selectedRange())
        case .other(let element): return TextInsertion.attribute(element, kAXSelectedTextAttribute) as? String
        }
    }

    func string(in range: NSRange) -> String? {
        switch self {
        case .own(let view): return Self.part(of: view.string, range)
        case .other(let element):
            var asked = CFRange(location: range.location, length: range.length)
            var result: CFTypeRef?
            if let value = AXValueCreate(.cfRange, &asked),
               AXUIElementCopyParameterizedAttributeValue(element, kAXStringForRangeParameterizedAttribute as CFString, value, &result) == .success,
               let text = result as? String { return text }
            return (TextInsertion.attribute(element, kAXValueAttribute) as? String).flatMap { Self.part(of: $0, range) }
        }
    }

    private static func part(of text: String, _ range: NSRange) -> String? {
        let whole = text as NSString
        guard range.location >= 0, range.length >= 0, range.location <= whole.length, range.length <= whole.length - range.location else { return nil }
        return whole.substring(with: range)
    }

    private func mark(_ range: NSRange) {
        switch self {
        case .own(let view): view.setSelectedRange(range)
        case .other(let element):
            var wanted = CFRange(location: range.location, length: range.length)
            if let value = AXValueCreate(.cfRange, &wanted) {
                AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, value)
            }
        }
    }

    func holds(_ text: String, selectedAt range: NSRange) -> Bool {
        selection == range && (selectedText ?? string(in: range)) == text
    }

    /// Markiert `range`, aber nur, wenn dort `text` steht. Geprüft wird auch danach: Nicht jede App folgt der Bitte.
    func select(_ range: NSRange, holding text: String) -> Bool {
        let before = selection
        guard string(in: range) == text else { return false }
        mark(range)
        for attempt in 0..<4 {
            if holds(text, selectedAt: range) { return true }
            if case .own = self { break }
            if attempt < 3 { usleep(20_000) }  // Browser brauchen einen Moment
        }
        if let before { mark(before) }
        return false
    }

    /// Setzt den Cursor hinter `range`, wenn dort noch die Markierung von Steno steht.
    func unselect(_ range: NSRange, holding text: String) {
        if holds(text, selectedAt: range) { mark(NSRange(location: range.location + range.length, length: 0)) }
    }

    func isEditable(in app: NSRunningApplication) -> Bool {
        switch self {
        case .own(let view): return view.isEditable
        case .other(let element): return FieldText.Traits(element, in: app).isEditable
        }
    }

    /// Wo das Ende von `text` hinter `kept` steht, sofern `text` vollständig direkt vor dem Cursor steht und nichts markiert ist.
    func tail(of text: String, keeping kept: String) -> (range: NSRange, text: String)? {
        let length = (text as NSString).length, keptLength = (kept as NSString).length
        guard let cursor = selection, cursor.length == 0, cursor.location >= length, length > keptLength,
              string(in: NSRange(location: cursor.location - length, length: length)) == text else { return nil }
        return (NSRange(location: cursor.location - length + keptLength, length: length - keptLength),
                (text as NSString).substring(from: keptLength))
    }
}

extension FieldText.Traits {
    init(_ element: AXUIElement, in app: NSRunningApplication) {
        let classes = TextInsertion.attribute(element, "AXDOMClassList") as? [String]
        role = TextInsertion.attribute(element, kAXRoleAttribute) as? String ?? ""
        isSecure = TextInsertion.isPasswordField(element)
        // Auch das Terminal in VS Code: Dort landet Eingefügtes an der Eingabezeile, nicht auf der Markierung.
        isTerminal = TextInsertion.isTerminal(app) || classes?.contains { $0.hasPrefix("xterm") } == true
        isSettable = TextInsertion.isSettable(element, kAXValueAttribute) || TextInsertion.attribute(element, "AXEditableAncestor") != nil
        isWeb = classes != nil
        isTypingApp = TextInsertion.isTypingApp(app)
        characters = TextInsertion.attribute(element, kAXNumberOfCharactersAttribute) as? Int ?? 0
    }
}
