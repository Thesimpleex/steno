import AppKit
import ApplicationServices

/// Wo gerade geschrieben wird – damit die Blase nicht genau darüber liegt.
///
/// Fragt nur nach Lage und Größe, nie nach dem Inhalt. Antwortet die App nicht rasch, gilt der Ort als unbekannt.
enum FieldLocator {
    /// Beides in Bildschirmkoordinaten wie bei NSScreen (Ursprung unten links).
    struct Place: Equatable {
        var field: CGRect
        var caret: CGRect?
    }

    private static let queue = DispatchQueue(label: "steno.field", qos: .userInteractive)

    /// Nur auf dem Hauptthread; die Antwort kommt ebenfalls dort, für ein Feld in Steno selbst sofort.
    static func locate(then done: @escaping (Place?) -> Void) {
        if let view = NSApp.keyWindow?.firstResponder as? NSTextView, view.isEditable, let window = view.window {
            // Bedienungshilfen-Abfragen an sich selbst würden den Hauptthread blockieren.
            return done(Place(field: window.convertToScreen(view.convert(view.visibleRect, to: nil))))
        }
        guard let app = NSWorkspace.shared.frontmostApplication, app != .current, app.processIdentifier > 0,
              let top = NSScreen.screens.first?.frame.maxY else { return done(nil) }
        let pid = app.processIdentifier
        queue.async {
            let place = ask(pid).map { place in
                Place(field: flip(place.field, top: top), caret: place.caret.map { flip($0, top: top) })
            }
            DispatchQueue.main.async { done(place) }
        }
    }

    /// Die Bedienungshilfen zählen von oben links am Hauptbildschirm.
    static func flip(_ rect: CGRect, top: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: top - rect.maxY, width: rect.width, height: rect.height)
    }

    private static func ask(_ pid: pid_t) -> Place? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        // Chromium/Electron-Apps legen ihre Felder erst damit offen, wie beim Einfügen.
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        var focused = attribute(app, kAXFocusedUIElementAttribute)
        if focused == nil {
            usleep(60_000)  // Chromium braucht nach dem Einschalten einen Moment
            focused = attribute(app, kAXFocusedUIElementAttribute)
        }
        guard let value = focused, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let field = value as! AXUIElement
        AXUIElementSetMessagingTimeout(field, 0.25)
        guard takesText(role: attribute(field, kAXRoleAttribute) as? String ?? "",
                        editable: isSettable(field, kAXSelectedTextRangeAttribute) || isSettable(field, kAXValueAttribute))
        else { return nil }
        var origin = CGPoint.zero, size = CGSize.zero
        guard let position = axValue(attribute(field, kAXPositionAttribute)), AXValueGetValue(position, .cgPoint, &origin),
              let extent = axValue(attribute(field, kAXSizeAttribute)), AXValueGetValue(extent, .cgSize, &size),
              size.width > 20, size.height > 8 else { return nil }
        return Place(field: CGRect(origin: origin, size: size), caret: caret(in: field))
    }

    /// Den Fokus kann auch ein Knopf oder eine Liste haben. Dafür muss die Blase nicht ausweichen. Eine Textauswahl beweist
    /// nichts: Chromium meldet sie für jedes Element.
    static func takesText(role: String, editable: Bool) -> Bool {
        if ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"].contains(role) { return true }
        // Editoren im Browser sind manchmal nur eine Gruppe, dann zählt, ob sich etwas ändern lässt.
        return editable && ["AXGroup", "AXWebArea", "AXUnknown", ""].contains(role)
    }

    private static func isSettable(_ element: AXUIElement, _ name: String) -> Bool {
        var settable: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(element, name as CFString, &settable) == .success && settable.boolValue
    }

    private static func caret(in field: AXUIElement) -> CGRect? {
        guard let selection = axValue(attribute(field, kAXSelectedTextRangeAttribute)) else { return nil }
        var result: CFTypeRef?
        var bounds = CGRect.zero
        guard AXUIElementCopyParameterizedAttributeValue(field, kAXBoundsForRangeParameterizedAttribute as CFString,
                                                         selection, &result) == .success,
              let value = axValue(result), AXValueGetValue(value, .cgRect, &bounds),
              (6...120).contains(bounds.height) else { return nil }
        return bounds
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private static func axValue(_ value: CFTypeRef?) -> AXValue? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        return (value as! AXValue)
    }
}

/// Wie weit die Blase nach oben rückt, damit das Eingabefeld frei bleibt.
enum BubblePlacement {
    static let gap: CGFloat = 12

    /// `bubble`: die Fläche am gewohnten Platz über dem Dock, so groß, wie sie werden kann. `area`: der nutzbare Bildschirm.
    static func lift(for bubble: CGRect, avoiding place: FieldLocator.Place?, in area: CGRect) -> CGFloat {
        guard let place else { return 0 }
        // Ein ganzes Dokument lässt sich nicht freihalten, dort zählt die Zeile mit dem Cursor.
        let small = place.field.height <= area.height * 0.35
        guard let taken = small ? place.field : place.caret, taken.insetBy(dx: 0, dy: -gap).intersects(bubble) else { return 0 }
        let lift = taken.maxY + gap - bubble.minY
        return bubble.maxY + lift <= area.maxY ? max(0, lift) : 0
    }
}
