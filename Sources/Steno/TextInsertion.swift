import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Text an der Cursorposition einfügen – über die Zwischenablage und ⌘V, danach bekommt
/// die Zwischenablage ihren alten Inhalt zurück.
enum TextInsertion {
    /// Terminals und Editoren melden ihr Eingabefeld nicht zuverlässig über die Bedienungshilfen.
    private static let typingApps: Set<String> = terminals.union([
        "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "dev.zed.Zed", "com.exafunction.windsurf", "com.apple.dt.Xcode",
    ])
    /// Dort lässt sich eine Markierung nicht ersetzen: Eingefügt wird immer an der Eingabezeile.
    private static let terminals: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.Warp-Stable",
        "net.kovidgoyal.kitty", "org.alacritty", "com.github.wez.wezterm",
    ]
    private static let textRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]
    private static let controlRoles: Set<String> = [
        "AXSlider", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXIncrementor", "AXScrollBar",
        "AXSplitter", "AXColorWell", "AXDisclosureTriangle", "AXMenuButton", "AXStepper",
    ]

    // MARK: Wohin geht der Text?

    struct Target {
        /// Steht der Cursor in einem Feld, in das man tippen kann?
        var canType = false
        /// Das Zeichen direkt vor dem Cursor: "" am Feldanfang, nil wenn nicht lesbar (z. B. im Terminal).
        var characterBefore: String?
        /// Die App, die beim Nachsehen die Tastatur hatte – auch Steno selbst.
        var app: NSRunningApplication?
        /// Das Feld darin, sofern die App es verrät.
        var field: FieldText.Field?

        /// Hat sie die Tastatur noch? `ownField`: Ein Textfeld in Steno hat sie gerade – das Notizfeld auch dann, wenn
        /// Steno nicht vorn ist.
        func isCurrent(frontmost: NSRunningApplication?, ownField: Bool) -> Bool {
            guard let app else { return false }
            return app == .current ? ownField : !ownField && frontmost == app
        }

        /// Ist das die App, in der Return gedrückt wurde? Nur dorthin darf das Return nachher gehen.
        func belongs(to receiver: Receiver) -> Bool {
            guard let app else { return false }
            return Receiver(app) == receiver
        }
    }

    /// Die App, die beim Druck auf Return die Tastatur hatte.
    struct Receiver: Equatable {
        var pid: pid_t
        var bundleID: String?

        init(_ app: NSRunningApplication?) {
            pid = app?.processIdentifier ?? 0
            bundleID = app?.bundleIdentifier
        }
    }

    /// Wer jetzt die Tastatur hat – ein eigenes Feld zählt als Steno. Nur auf dem Hauptthread.
    static var keyboardReceiver: Receiver {
        Receiver(ownField != nil ? .current : NSWorkspace.shared.frontmostApplication)
    }

    /// Der Mac ist gesperrt oder schläft: nichts tippen, auch kein Return – es ginge womöglich ins Passwortfeld des
    /// Sperrbildschirms. Nur auf dem Hauptthread.
    static var isPaused = false

    /// Ob überhaupt getippt werden darf. Die Meldung vom Sperren kommt manchmal etwas später, deshalb zusätzlich nachsehen.
    static var mayType: Bool { !isPaused && !IsSecureEventInputEnabled() && !ScreenLock.isLocked }

    /// Die Bedienungshilfen warten auf eine hängende App bis zu einer Sekunde – deshalb eine eigene Queue.
    static let queue = DispatchQueue(label: "steno.insertion", qos: .userInitiated)

    /// Fragt im Hintergrund, wohin ein Text ginge. Die Antwort kommt auf dem Hauptthread, in der Reihenfolge der
    /// Fragen. Ohne `probe` wird nichts gefragt, die Reihenfolge gilt trotzdem.
    static func inspect(probe: Bool = true, then done: @escaping (Target) -> Void) {
        var app: NSRunningApplication?
        // Bei sicherer Tastatureingabe (Passwortfeld, Terminal) nie einfügen.
        if probe, mayType {
            // Ein eigenes Feld zuerst: Das Notizfeld hat die Tastatur, auch wenn macOS Steno dafür nicht nach vorn lässt.
            app = ownField != nil ? .current : NSWorkspace.shared.frontmostApplication
        }
        // Bedienungshilfen-Abfragen an sich selbst würden den Hauptthread blockieren – dort direkt nachsehen.
        let own = app == .current
        queue.async {
            let other = own ? nil : app.map(target(of:))
            DispatchQueue.main.async { done(own ? ownTarget : other ?? Target()) }
        }
    }

    private static func target(of app: NSRunningApplication) -> Target {
        let typing = isTypingApp(app)
        switch focus(in: app) {
        case .field(let field):
            guard typing || accepts(field) else { return Target() }
            return Target(canType: true, characterBefore: characterBefore(in: field), app: app, field: .other(field))
        case .nothing: return Target(canType: typing, app: app)
        // Die App gibt keine Auskunft (hängt kurz, oder macOS kennt ihren Prozess gerade nicht):
        // dann trotzdem einfügen – das Diktat soll dort landen, wo der Cursor steht.
        case .unknown: return Target(canType: true, app: app)
        }
    }

    static func isTypingApp(_ app: NSRunningApplication) -> Bool {
        app.bundleIdentifier.map { typingApps.contains($0) || $0.hasPrefix("com.jetbrains.") } ?? false
    }

    static func isTerminal(_ app: NSRunningApplication) -> Bool {
        app.bundleIdentifier.map(terminals.contains) ?? false
    }

    /// Dorthin wird nie geschrieben, und gelesen wird dort auch nichts.
    static func isPasswordField(_ field: AXUIElement) -> Bool {
        attribute(field, kAXSubroleAttribute) as? String == "AXSecureTextField"
    }

    private static func accepts(_ field: AXUIElement) -> Bool {
        if isPasswordField(field) { return false }
        let role = attribute(field, kAXRoleAttribute) as? String ?? ""
        if textRoles.contains(role) { return true }
        if controlRoles.contains(role) { return false }
        return isSettable(field, kAXSelectedTextRangeAttribute) || isSettable(field, kAXValueAttribute)
    }

    private static func characterBefore(in field: AXUIElement) -> String? {
        guard let value = attribute(field, kAXSelectedTextRangeAttribute), CFGetTypeID(value) == AXValueGetTypeID()
        else { return nil }
        var selection = CFRange()
        guard AXValueGetValue(value as! AXValue, .cfRange, &selection) else { return nil }
        guard selection.location > 0 else { return "" }
        var previous = CFRange(location: selection.location - 1, length: 1)
        guard let range = AXValueCreate(.cfRange, &previous) else { return nil }
        var result: CFTypeRef?
        let status = AXUIElementCopyParameterizedAttributeValue(field, kAXStringForRangeParameterizedAttribute as CFString,
                                                                range, &result)
        return status == .success ? result as? String : nil
    }

    /// Das Textfeld in Steno, das gerade die Tastatur hat. Nur auf dem Hauptthread.
    static var ownField: NSTextView? { system.ownField() }

    /// Ein Textfeld in Steno selbst. Nur auf dem Hauptthread.
    private static var ownTarget: Target {
        guard let view = ownField else { return Target() }
        let text = view.string as NSString
        let location = view.selectedRange().location
        let before = location > 0 && location <= text.length ? text.substring(with: NSRange(location: location - 1, length: 1)) : ""
        return Target(canType: true, characterBefore: before, app: .current, field: .own(view))
    }

    /// Hat noch die App die Tastatur, in der nachgesehen wurde – und kam keine sichere Tastatureingabe dazwischen?
    /// Nur auf dem Hauptthread.
    static func hasKeyboard(_ target: Target) -> Bool {
        system.mayType() && target.isCurrent(frontmost: NSWorkspace.shared.frontmostApplication, ownField: ownField != nil)
    }

    /// Zwischenablage und Tastatur. Die Tests setzen eigene ein: Die echte Ablage und fremde Apps bleiben unberührt.
    struct System {
        var pasteboard = NSPasteboard.general
        var mayType: () -> Bool = { TextInsertion.mayType }
        var ownField: () -> NSTextView? = {
            guard let view = NSApp.keyWindow?.firstResponder as? NSTextView, view.isEditable else { return nil }
            return view
        }
        /// Drückt die Taste, auf Wunsch mit ⌘.
        var press: (_ key: CGKeyCode, _ withCommand: Bool) -> Void = TextInsertion.press
    }
    static var system = System()

    /// Hängt eine App, sollen Abfragen an sie Steno nicht mitreißen.
    static func limitWaitingForOtherApps() {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 1.0)
    }

    /// Was die Bedienungshilfen über das aktive Element der App sagen.
    enum Focus {
        case field(AXUIElement)
        case nothing  // Die App meldet kein aktives Element.
        case unknown  // Die App gibt keine Auskunft.
    }

    static func focus(in app: NSRunningApplication) -> Focus {
        guard let pid = processID(of: app) else { return .unknown }
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, 1.0)
        // Chromium/Electron-Apps (Slack, Discord, Chrome …) legen ihre Felder erst damit offen.
        AXUIElementSetAttributeValue(element, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        var focused: CFTypeRef?
        var status = AXUIElementCopyAttributeValue(element, kAXFocusedUIElementAttribute as CFString, &focused)
        if status == .noValue {
            usleep(60_000)  // Chromium braucht nach dem Einschalten einen Moment
            status = AXUIElementCopyAttributeValue(element, kAXFocusedUIElementAttribute as CFString, &focused)
        }
        switch status {
        case .success:
            guard let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return .nothing }
            return .field(focused as! AXUIElement)
        // Ohne Bedienungshilfen-Freigabe klappt auch ⌘V nicht: dann lieber anzeigen.
        case .apiDisabled: return .nothing
        // Führt macOS den Prozess gerade nicht richtig, ist auch „kein Feld aktiv“ nicht verlässlich.
        case .noValue: return app.processIdentifier > 0 ? .nothing : .unknown
        default: return .unknown
        }
    }

    /// Die Prozessnummer der App. Nach einem Hintergrund-Update von Safari meldet macOS für die noch
    /// laufende Instanz manchmal keine (−1) – dann über den Programmpfad suchen.
    private static func processID(of app: NSRunningApplication) -> pid_t? {
        if app.processIdentifier > 0 { return app.processIdentifier }
        guard let path = app.executableURL?.path else { return nil }
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return nil }
        var pids = [pid_t](repeating: 0, count: Int(count) + 32)
        let filled = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        for pid in pids.prefix(Int(max(filled, 0))) where pid > 0 {
            if proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0, String(cString: buffer) == path { return pid }
        }
        return nil
    }

    static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    static func isSettable(_ element: AXUIElement, _ name: String) -> Bool {
        var settable: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(element, name as CFString, &settable) == .success && settable.boolValue
    }

    // MARK: Zwischenablage

    private typealias Snapshot = [[(NSPasteboard.PasteboardType, Data)]]
    private static var savedClipboard: Snapshot?
    private static var pendingRestore: DispatchWorkItem?
    private static var ownChange = -1
    /// Zählt die ⌘C von Steno mit.
    private static var copies = 0
    private static var nextPaste = Date.distantPast
    /// Der höchste Änderungszähler der Zwischenablage, den Steno selbst erzeugt hat (Einfügen, Zurücklegen, Kopieren).
    /// Was darüber liegt, kam von außen – etwa ein Screenshot. Nur auf dem Hauptthread benutzen.
    private(set) static var ownChangeCount = 0

    /// `send`: danach Return drücken, etwa um eine Chatnachricht abzuschicken. Text und Return gehen nur an die App, die
    /// beim Nachsehen die Tastatur hatte – hat sie inzwischen eine andere, kommt stattdessen `missed`.
    /// `pasted` kommt nur, wenn wirklich eingefügt wurde; `sent`: Return ging auch hinterher.
    /// `confirm`: letzte Rückfrage direkt vor dem ⌘V, etwa ob die Markierung noch da ist.
    static func paste(_ text: String, into target: Target, send: Bool = false, confirm: Confirmation? = nil,
                      missed: @escaping () -> Void, pasted: @escaping (_ sent: Bool) -> Void = { _ in }) {
        // Kurz nach dem letzten Einfügen warten, bis die App den Text gelesen hat – sonst bekäme sie schon den neuen.
        let wait = nextPaste.timeIntervalSinceNow
        if wait > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
                paste(text, into: target, send: send, confirm: confirm, missed: missed, pasted: pasted)
            }
            return
        }
        guard hasKeyboard(target) else { return missed() }
        let pasteboard = system.pasteboard
        saveClipboard(pasteboard)

        // Nur auf diesem Mac: nicht per Universal Clipboard an iPhone oder iPad weiterreichen.
        pasteboard.prepareForNewContents(with: .currentHostOnly)
        pasteboard.setString(text, forType: .string)
        // Konvention für Clipboard-Manager: nicht in deren Verlauf aufnehmen.
        pasteboard.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        let change = pasteboard.changeCount
        ownChange = change
        ownChangeCount = change
        nextPaste = Date.now.addingTimeInterval(confirm == nil ? 0.4 : longestConfirmation)

        let restore = DispatchWorkItem { restoreClipboard(pasteboard, ifStillAt: change) }
        pendingRestore = restore
        // Großzügig warten: langsame Apps (Electron, Remote-Desktop) lesen die Ablage erst spät. Mit Rückfrage geht es um
        // markierten Text, den sonst der alte Inhalt überschriebe: Dann sagt `restoreSoon`, wann er angekommen ist.
        let restoreLater = { DispatchQueue.main.asyncAfter(deadline: .now() + (confirm == nil ? 1.5 : 5), execute: restore) }
        if confirm == nil { restoreLater() }
        // Nach einer Rückfrage ohne Einfügen soll der neue Text nicht noch Sekunden in der Ablage liegen.
        let giveUp = {
            if confirm != nil, pendingRestore === restore {
                restore.perform()
                restore.cancel()
            }
            missed()
        }

        let press = {
            guard hasKeyboard(target) else { return giveUp() }
            system.press(KeyLayout.v, true)
            guard send else { return pasted(false) }
            // Erst abschicken, wenn die App den Text eingesetzt hat.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                let sent = hasKeyboard(target)
                if sent { pressReturn() }
                pasted(sent)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            guard let confirm else { return press() }
            confirm { confirmed in
                // Eine hängende App kann so lange brauchen, dass inzwischen etwas anderes in der Ablage liegt.
                let ours = pasteboard.changeCount == change
                if ours { nextPaste = Date.now.addingTimeInterval(0.4) }
                restoreLater()
                if confirmed, ours { press() } else { giveUp() }
            }
        }
    }

    /// `text` steht nachweislich im Feld: Die Zwischenablage bekommt gleich ihren alten Inhalt zurück.
    static func restoreSoon(after text: String) {
        guard let pending = pendingRestore, system.pasteboard.string(forType: .string) == text else { return }
        let change = ownChange
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            guard pendingRestore === pending, ownChange == change else { return }
            pending.perform()
            pending.cancel()
        }
    }

    /// Antwortet auf dem Hauptthread.
    typealias Confirmation = (@escaping (Bool) -> Void) -> Void
    private static let longestConfirmation = 3.0

    /// Holt den markierten Text über ⌘C, für Apps, die ihn nicht über die Bedienungshilfen verraten. Die Zwischenablage
    /// bekommt danach gleich ihren alten Inhalt zurück. nil: nichts markiert, oder die App hat nicht mehr die Tastatur.
    static func copySelection(in target: Target, then done: @escaping (String?) -> Void) {
        let wait = nextPaste.timeIntervalSinceNow
        if wait > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { copySelection(in: target, then: done) }
            return
        }
        guard hasKeyboard(target) else { return done(nil) }
        let pasteboard = system.pasteboard
        copies += 1
        let holdsOwnText = pendingRestore != nil && pasteboard.changeCount == ownChange
        saveClipboard(pasteboard)
        let saved = savedClipboard
        let before = pasteboard.changeCount
        let started = ProcessInfo.processInfo.systemUptime
        let deadline = Date.now.addingTimeInterval(1.5)
        nextPaste = deadline.addingTimeInterval(0.1)
        system.press(KeyLayout.c, true)
        func look() {
            // Erst leert die App die Ablage, dann schreibt sie hinein – dazwischen steht noch nichts da.
            let copied = pasteboard.changeCount != before && pasteboard.types?.isEmpty == false
            guard copied || Date.now >= deadline else { return DispatchQueue.main.asyncAfter(deadline: .now() + 0.02, execute: look) }
            nextPaste = .now
            // Hat der Nutzer seither getippt oder geklickt, ist es vielleicht seine eigene Kopie: Die bleibt.
            if copied, HotKeyMonitor.lastInput > started {
                (savedClipboard, pendingRestore) = (nil, nil)
                return done(nil)
            }
            let text = copied ? copiedSelection(in: pasteboard) : nil
            if copied {
                restoreClipboard(pasteboard, ifStillAt: pasteboard.changeCount)
            } else if holdsOwnText {
                // Es liegt noch ein eigener Text von eben darin. Vielleicht hat die App ihn noch nicht gelesen.
                let change = ownChange
                let restore = DispatchWorkItem {
                    restoreClipboard(pasteboard, ifStillAt: HotKeyMonitor.lastInput < started ? pasteboard.changeCount : change)
                }
                pendingRestore = restore
                DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: restore)
            } else {
                (savedClipboard, pendingRestore) = (nil, nil)
                undoLateCopy(in: pasteboard, since: before, saved: saved, started: started, until: .now + 5)
            }
            done(text)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02, execute: look)
    }

    /// Eine App, die gerade hängt, kopiert womöglich erst jetzt. Auch dann kommt der alte Inhalt zurück – außer der Nutzer hat
    /// seither getippt oder geklickt und vielleicht selbst kopiert.
    /// `before`: der Änderungszähler vor dem ⌘C.
    private static func undoLateCopy(in pasteboard: NSPasteboard, since before: Int, saved: Snapshot?, started: TimeInterval, until end: Date) {
        let own = ownChangeCount
        let copy = copies
        func look() {
            guard copies == copy, HotKeyMonitor.lastInput < started, pendingRestore == nil, ownChangeCount == own else { return }
            let isEmpty = pasteboard.types?.isEmpty != false
            // Geleert, aber noch nicht beschrieben: Da kommt noch etwas.
            guard pasteboard.changeCount != before, !isEmpty || Date.now >= end else {
                if Date.now < end { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: look) }
                return
            }
            guard let saved else { return }
            savedClipboard = saved
            restoreClipboard(pasteboard, ifStillAt: pasteboard.changeCount)
        }
        look()
    }

    /// Ohne Markierung kopieren viele Editoren die ganze Zeile samt Umbruch, der Finder kopiert Dateien. Beides zählt nicht.
    static func copiedSelection(in pasteboard: NSPasteboard) -> String? {
        guard pasteboard.types?.contains(.fileURL) != true, let text = pasteboard.string(forType: .string),
              text.contains(where: { !$0.isWhitespace }) else { return nil }
        // VS Code und seine Ableger schreiben dazu, ob wirklich etwas markiert war.
        if let details = pasteboard.data(forType: NSPasteboard.PasteboardType("org.chromium.web-custom-data")) {
            for (isEmpty, result) in [("true", nil), ("false", text)] {
                if let mark = "\"isFromEmptySelection\":\(isEmpty)".data(using: .utf16LittleEndian), details.range(of: mark) != nil { return result }
            }
        }
        let isWholeLine = text.last?.isNewline == true && !text.dropLast().contains(where: \.isNewline)
        return isWholeLine ? nil : text
    }

    /// Merkt sich den Inhalt der Zwischenablage, bevor Steno sie kurz benutzt.
    private static func saveClipboard(_ pasteboard: NSPasteboard) {
        // Liegt von eben noch unser eigener Text in der Ablage, gilt weiter der Stand von davor.
        // Hat der Nutzer inzwischen selbst etwas kopiert, wird das gesichert.
        if let pending = pendingRestore, pasteboard.changeCount == ownChange {
            pending.cancel()
        } else {
            pendingRestore?.cancel()
            savedClipboard = restorableContents(of: pasteboard)
        }
    }

    /// Legt den gemerkten Inhalt zurück – außer es kam inzwischen etwas Neues dazu.
    private static func restoreClipboard(_ pasteboard: NSPasteboard, ifStillAt change: Int) {
        defer { savedClipboard = nil; pendingRestore = nil }
        guard pasteboard.changeCount == change else { return }
        pasteboard.clearContents()  // unser Diktat nicht in der Ablage liegen lassen; der alte Inhalt gilt wieder normal
        ownChangeCount = pasteboard.changeCount
        guard let saved = savedClipboard, !saved.isEmpty else { return }
        pasteboard.writeObjects(saved.map { entries in
            let item = NSPasteboardItem()
            entries.forEach { item.setData($0.1, forType: $0.0) }
            return item
        })
        ownChangeCount = pasteboard.changeCount
    }

    /// Was nach dem Einfügen zurück in die Ablage darf. Passwörter (von Passwort-Managern als „concealed“
    /// markiert), flüchtige Inhalte, zugesagte Dateien und sehr große Inhalte werden nicht aufbewahrt.
    private static func restorableContents(of pasteboard: NSPasteboard) -> Snapshot? {
        let types = Set((pasteboard.types ?? []).map(\.rawValue))
        let skip: Set = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType",
                         "org.nspasteboard.AutoGeneratedType", "com.apple.pasteboard.promised-file-url"]
        guard types.isDisjoint(with: skip) else { return nil }
        var total = 0
        var snapshot: Snapshot = []
        for item in pasteboard.pasteboardItems ?? [] {
            var entries: [(NSPasteboard.PasteboardType, Data)] = []
            for type in item.types {
                guard let data = item.data(forType: type) else { continue }
                total += data.count
                if total > 20_000_000 { return nil }  // sehr große Inhalte nicht im Speicher halten
                entries.append((type, data))
            }
            snapshot.append(entries)
        }
        return snapshot
    }

    static func copy(_ text: String) {
        system.pasteboard.clearContents()
        system.pasteboard.setString(text, forType: .string)
        ownChangeCount = system.pasteboard.changeCount
    }

    private static func press(_ key: CGKeyCode, withCommand: Bool) {
        withCommand ? pressCommand(key) : pressAlone(key)
    }

    private static func pressCommand(_ letter: CGKeyCode) {
        let source = CGEventSource(stateID: .privateState)
        let command: CGKeyCode = 0x37
        for (key, down) in [(command, true), (letter, true), (letter, false), (command, false)] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down) else { return }
            event.setIntegerValueField(.eventSourceUserData, value: HotKeyMonitor.ownEventMarker)
            if key == letter || down { event.flags = .maskCommand }
            event.post(tap: .cghidEventTap)
        }
    }

    /// Löscht, was gerade markiert ist. false: Eine andere App hat inzwischen die Tastatur.
    static func deleteSelection(in target: Target) -> Bool {
        guard hasKeyboard(target) else { return false }
        system.press(CGKeyCode(kVK_Delete), false)
        return true
    }

    /// Ein verschlucktes Return, das doch nichts abschickt, bekommt die App zurück – aber nur die, in der es gedrückt
    /// wurde, und nie bei sicherer Tastatureingabe. Nur auf dem Hauptthread.
    static func pressReturn(in receiver: Receiver) {
        guard mayType, keyboardReceiver == receiver else { return }
        pressReturn()
    }

    private static func pressReturn() { system.press(CGKeyCode(kVK_Return), false) }

    /// Wie ⌘V markiert, damit der eigene Tastatur-Abgriff es durchlässt.
    private static func pressAlone(_ key: CGKeyCode) {
        let source = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down) else { return }
            event.setIntegerValueField(.eventSourceUserData, value: HotKeyMonitor.ownEventMarker)
            event.post(tap: .cghidEventTap)
        }
    }
}
