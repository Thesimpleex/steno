import AppKit
import SwiftUI

/// Wie die Aufnahme angezeigt wird. Automatisch: an der Notch, wenn der Bildschirm eine hat, sonst als Blase.
enum OverlayStyle: String, CaseIterable, Identifiable {
    case automatic, notch, bubble

    var id: String { rawValue }

    var name: String {
        switch self {
        case .automatic: return L("Automatisch")
        case .notch: return L("An der Notch")
        case .bubble: return L("Blase")
        }
    }

    var detail: String {
        switch self {
        case .automatic: return L("An der Notch, wenn dein Bildschirm eine hat – sonst als Blase unten.")
        case .notch: return L("Kommt unter der Notch hervor – ohne Notch unter der Menüleiste.")
        case .bubble: return L("Schwebt unten in der Mitte über dem Dock.")
        }
    }
}

/// Helles oder dunkles Glas. Hell schwebt die Anzeige unter der Kamera, denn die lässt sich nicht aufhellen; dunkel wächst
/// sie aus ihr heraus.
enum OverlayTone: String, CaseIterable, Identifiable {
    case light, dark, system

    var id: String { rawValue }

    var name: String {
        switch self {
        case .light: return L("Hell")
        case .dark: return L("Dunkel")
        case .system: return L("Wie das System")
        }
    }

    var isLight: Bool {
        switch self {
        case .light: return true
        case .dark: return false
        case .system: return NSApplication.shared.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua
        }
    }
}

/// Die Aufnahme-Anzeige: an der Notch oder als Blase über dem Dock.
final class NotchOverlay {
    let model = OverlayModel()
    var style = OverlayStyle.automatic
    var tone = OverlayTone.light { didSet { if tone != oldValue { followTone() } } }
    private var appearance: NSKeyValueObservation?
    /// Klick auf die Meeting-Anzeige; übergibt, wo sie auf dem Bildschirm steht.
    var onNote: ((NSRect) -> Void)?
    var onScreenshot: (() -> Void)?
    private(set) var panel: NSPanel
    private let locate: (@escaping (FieldLocator.Place?) -> Void) -> Void
    private let opacity: CGFloat
    private let activeScreen: () -> NSScreen?
    private var hideWork: DispatchWorkItem?
    private var hideDue: Date?  // wann eine Meldung oder ein Ergebnis von selbst verschwindet
    private var generation = 0  // jede neue Anzeige macht ältere, noch ausstehende Animationen ungültig
    private var mouseTimer: Timer?
    private var previewTimer: Timer?
    private var hovering = false
    /// Die Aufnahme ist gemeldet, die Blase wartet noch auf die Auskunft, wo das Eingabefeld liegt.
    private var opening = false
    /// So weit ist die Blase nach oben gerückt, damit das Eingabefeld frei bleibt. Gilt, bis sie wieder verschwindet.
    private var lift: CGFloat = 0
    private static let canvas = CGSize(width: 700, height: 240)
    /// Abstand der Blase zum unteren Rand des Fensters – Platz für ihren Schatten.
    static let bubbleInset: CGFloat = 16

    /// Die Vorgaben ändern nur Tests: eine erfundene Auskunft, niemand sieht zu, und ein fester Bildschirm – der echte
    /// wechselt, sobald nebenan jemand ein Fenster auf dem anderen Monitor nach vorn holt.
    init(locate: @escaping (@escaping (FieldLocator.Place?) -> Void) -> Void = FieldLocator.locate, opacity: CGFloat = 1,
         activeScreen: @escaping () -> NSScreen? = NotchOverlay.activeScreen) {
        self.locate = locate
        self.opacity = opacity
        self.activeScreen = activeScreen
        panel = Self.makePanel()
        let host = FirstClickHostingView(rootView: OverlayView(model: model, overlay: nil))
        panel.contentView = host
        host.rootView = OverlayView(model: model, overlay: self)
        // Monitor an- oder abgesteckt, Anordnung geändert: Was gerade zu sehen ist, zieht auf den passenden Bildschirm um.
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil,
                                               queue: .main) { [weak self] _ in
            // Geht gerade eine Aufnahme auf, sucht sie sich ihren Bildschirm gleich selbst.
            guard let self, self.model.state != .hidden, !self.opening else { return }
            self.moveToActiveScreen()
        }
        appearance = NSApplication.shared.observe(\.effectiveAppearance) { [weak self] _, _ in
            DispatchQueue.main.async { self?.followTone() }
        }
        // Schreibtisch gewechselt, während etwas zu sehen ist (etwa die Meeting-Anzeige): Das Fenster muss mitkommen.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil,
                                                          queue: .main) { [weak self] _ in
            guard let self, self.panel.isVisible, !self.panel.isOnActiveSpace else { return }
            self.replacePanel()
        }
    }

    /// Hell oder dunkel gewechselt, während etwas zu sehen ist (etwa die Meeting-Anzeige): Sie zieht gleich um.
    private func followTone() {
        guard tone.isLight != model.light, model.state != .hidden, !opening else { return }
        moveToActiveScreen()
    }

    private func geometry(on screen: NSScreen) -> NotchGeometry { NotchGeometry(screen, style: style, light: tone.isLight) }

    private func moveToActiveScreen() {
        // Eine Vorführung beginnt neu: `show` hielte ihren Zeitgeber an, und sie bliebe wie eine Aufnahme stehen.
        if previewTimer != nil { return preview() }
        let state = model.state, due = hideDue
        show(state)
        switch state {
        case .message, .result:  // `show` hat das Ausblenden abgesagt
            hovering = false  // steht die Maus noch darauf, merkt die nächste Abfrage das und hält die Anzeige fest
            hide(after: max(0.5, due?.timeIntervalSinceNow ?? 5))
        case .recording:
            // Dort liegt das Eingabefeld woanders. Erst im nächsten Durchlauf: Auf einem neuen Bildschirm geht die Anzeige
            // selbst erst dann auf.
            let shown = generation
            DispatchQueue.main.async { [weak self] in
                self?.locate { self?.makeRoom(for: $0, shown: shown) }
            }
        case .hidden, .working, .meeting: break
        }
    }

    private static func makePanel() -> NSPanel {
        let panel = EdgePanel(contentRect: NSRect(origin: .zero, size: canvas),
                              styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)  // über der Menüleiste
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        return panel
    }

    /// Manchmal hängt das Fenster nach einer Weile nur noch auf einem Schreibtisch fest, obwohl es auf allen sein soll –
    /// auf den anderen hört man dann nur den Ton. Das Verhalten neu zu setzen hilft nicht, ein frisches Fenster schon.
    private func replacePanel() {
        let old = panel
        let content = old.contentView
        old.contentView = NSView()
        panel = Self.makePanel()
        panel.contentView = content
        panel.ignoresMouseEvents = old.ignoresMouseEvents
        panel.alphaValue = opacity
        panel.setFrame(old.frame, display: false)
        panel.orderFrontRegardless()
        old.orderOut(nil)
    }

    func showRecording(handsFree: Bool, since start: Date = .now) {
        model.beginRecording(since: start)
        let state = OverlayModel.State.recording(handsFree: handsFree)
        guard let screen = activeScreen(), geometry(on: screen).bubble else { return show(state) }
        // Erst fragen, wo geschrieben wird, dann aufgehen: Eine Blase, die gleich nach dem Erscheinen wegrückt, stört mehr
        // als eine, die einen Wimpernschlag später kommt. Antwortet die App nicht, geht es nach 90 ms ohne sie los; kommt
        // die Antwort später doch noch, gleitet die Blase vom Feld weg.
        hideWork?.cancel()
        stopPreview()
        generation += 1
        let current = generation
        var shown = 0
        opening = true
        let open = { [weak self] (place: FieldLocator.Place?) in
            guard let self else { return }
            guard self.generation == current, self.opening else { return self.makeRoom(for: place, shown: shown) }
            self.show(state, avoiding: place)
            shown = self.generation
        }
        locate(open)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) { open(nil) }
    }

    /// Return während der Aufnahme: ein kleines ↩︎ zeigt, dass danach abgeschickt wird.
    func showSendHint() {
        withAnimation(.easeOut(duration: 0.15)) { model.willSend = true }
    }

    /// Legt das Fenster beim Start an und zeichnet es einmal unsichtbar – so muss das erste Einblenden nicht darauf warten.
    func warmUp() {
        guard let screen = NSScreen.main, !panel.isVisible else { return }
        model.light = tone.isLight
        model.geometry = geometry(on: screen)
        panel.setFrame(frame(for: model.geometry, on: screen), display: false)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        let current = generation
        DispatchQueue.main.async {
            guard self.generation == current else { return }
            self.panel.orderOut(nil)
            self.panel.alphaValue = self.opacity
        }
    }

    func showWorking() {
        model.stopClock()
        show(.working)
    }

    func showResult(_ text: String, copied: Bool = false) {
        model.copied = copied
        show(.result(text))
        hide(after: 15)
    }

    func showMessage(_ text: String, seconds: Double = 2.5) {
        show(.message(text))
        hide(after: seconds)
        announce(text)
    }

    /// VoiceOver liest Meldungen der Anzeige vor.
    private func announce(_ text: String) {
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    /// Der leise Hinweis, solange ein Meeting läuft. Diktat-Anzeigen legen sich vorübergehend darüber;
    /// `hide()` führt danach hierher zurück.
    func showMeeting(since start: Date, sources: MeetingSources) {
        model.meetingStart = start
        model.meetingSources = sources
        model.meetingLevels = MeetingLevels()
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { model.meetingRunning = true }
        if model.state == .hidden, !opening { show(.meeting) }
    }

    func endMeeting() {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.9)) { model.meetingRunning = false }
        if model.state == .meeting, !opening { hide() }  // eine Aufnahme, die gerade aufgeht, löst sie ohnehin ab
    }

    /// Kurze Bestätigung. Ein laufendes Diktat und ein angezeigtes Ergebnis bleiben stehen.
    func confirm(_ text: String) {
        guard !opening else { return }
        switch model.state {
        case .hidden, .meeting, .message: showMessage(text, seconds: 1.5)
        case .recording, .working, .result: break
        }
    }

    /// Kurze Vorführung mit erfundenem Pegel – für die Auswahl in den Einstellungen.
    func preview() {
        switch model.state {
        case .hidden, .meeting, .message: break
        case .recording where previewTimer != nil: break
        default: return  // nie über eine echte Aufnahme oder ein Ergebnis legen
        }
        model.beginRecording(since: .now)
        show(.recording(handsFree: false))
        let words = L("So sieht es aus, wenn du sprichst: Der Text wächst Wort für Wort mit.").split(separator: " ").map(String.init)
        var tick = 0
        previewTimer = Timer.scheduledTimer(withTimeInterval: 0.06, repeats: true) { [weak self] timer in
            tick += 1
            self?.model.push(level: Float(0.03 + 0.2 * abs(sin(Double(tick) * 0.45)) * abs(cos(Double(tick) * 0.17))))
            if tick >= 14, tick % 7 == 0 {
                let heard = min(words.count, (tick - 7) / 7 * 2)
                let sure = max(0, heard - 3)
                self?.model.liveText = LiveText(confirmed: words.prefix(sure).joined(separator: " "),
                                                tentative: words[sure..<heard].joined(separator: " "))
            }
            if tick >= 90 {
                timer.invalidate()
                self?.hide()
            }
        }
    }

    var isShowingRecording: Bool {
        if opening { return true }
        if case .recording = model.state { return true }
        return false
    }

    func hide() {
        hideWork?.cancel()
        stopPreview()
        generation += 1
        opening = false
        stopMouseTracking()
        guard model.state != .hidden || panel.isVisible else {
            // Abgebrochen, bevor sie aufging – inzwischen kann ein Meeting begonnen haben.
            if model.resting != .hidden { show(model.resting) }
            return
        }
        withAnimation(.spring(response: 0.32, dampingFraction: 0.9)) { model.state = model.resting }
        if model.state == .meeting { moveBubble(to: 0) }  // der Dauerhinweis steht wieder am gewohnten Platz
        if model.state.acceptsMouse { startMouseTracking() }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if self.model.state == .hidden { self.panel.orderOut(nil) }
            self.model.clearText()  // was gesagt wurde, bleibt nicht im Speicher liegen
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    fileprivate func copyResult() {
        guard case .result(let text) = model.state else { return }
        TextInsertion.copy(text)
        model.copied = true
        hide(after: 0.9)
    }

    fileprivate func openNote() {
        guard model.state == .meeting else { return }
        onNote?(activeArea)
    }

    fileprivate func takeScreenshot() {
        guard model.state == .meeting else { return }
        onScreenshot?()
    }

    private func show(_ state: OverlayModel.State, avoiding place: FieldLocator.Place? = nil) {
        hideWork?.cancel()
        hideDue = nil
        stopPreview()  // eine echte Aufnahme beendet die Vorführung, ohne selbst ausgeblendet zu werden
        generation += 1
        opening = false
        let current = generation
        guard let screen = activeScreen() else { return }
        let geometry = geometry(on: screen)
        if model.light != tone.isLight { model.light = tone.isLight }
        let appearing = model.state == .hidden || !panel.isVisible
        if case .recording = state {
            // Steht die Blase schon und die App sagt nichts, bleibt sie, wo sie ist: Unbekannt heißt nicht, dass dort Platz ist.
            if appearing || geometry != model.geometry {
                lift = lift(for: geometry, on: screen, avoiding: place)
            } else if place != nil {
                moveBubble(to: lift(for: geometry, on: screen, avoiding: place))
            }
        } else if appearing || geometry.centerX != model.geometry.centerX {
            lift = 0  // der Platz über dem Eingabefeld galt für den anderen Bildschirm
        }
        // Anderer Bildschirm oder Stil: erst die Ausgangsgröße dort zeichnen, dann aufziehen. Sonst ist sie schon
        // gezeichnet, und das Aufziehen beginnt gleich im nächsten Bild.
        let reset = geometry != model.geometry || (model.state != .hidden && !panel.isVisible)
        if model.state == .hidden || !panel.isVisible || reset {
            if reset {
                model.geometry = geometry
                model.state = .hidden
            }
            let frame = frame(for: geometry, on: screen)
            // Gleitet das Fenster gerade noch, gewänne sonst diese Bewegung.
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0
                panel.animator().setFrame(frame, display: false)
            }
            panel.setFrame(frame, display: false)
            panel.alphaValue = opacity  // falls das Vorzeichnen beim Start noch nicht fertig ist
            panel.orderFrontRegardless()
            if !panel.isOnActiveSpace { replacePanel() }
        }
        let open = { withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { self.model.state = state } }
        if reset {
            DispatchQueue.main.async { if self.generation == current { open() } }
        } else {
            open()
        }
        if state.acceptsMouse { startMouseTracking() } else { stopMouseTracking() }
    }

    /// Wo man gerade hinschaut: der Bildschirm mit dem vordersten Fenster der aktiven App – dort wird diktiert.
    /// Der Mauszeiger liegt bei zwei Bildschirmen oft auf dem anderen. Ohne solches Fenster zählt er doch.
    static func activeScreen() -> NSScreen? {
        let mouse = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]],
              let bounds = windows.first(where: { ($0[kCGWindowOwnerPID as String] as? pid_t) == pid
                                                    && ($0[kCGWindowLayer as String] as? Int) == 0 })?[kCGWindowBounds as String]
                as? NSDictionary,
              let rect = CGRect(dictionaryRepresentation: bounds)
        else { return mouse }
        return screen(for: rect, among: NSScreen.screens.map(\.frame)).map { NSScreen.screens[$0] } ?? mouse
    }

    /// Welcher Bildschirm den größten Teil des Fensters zeigt. `window` in Bildschirmkoordinaten mit Ursprung oben links
    /// (so liefert sie das Fenstersystem), `screens` wie bei NSScreen mit Ursprung unten links; der erste ist der Hauptbildschirm.
    static func screen(for window: CGRect, among screens: [CGRect]) -> Int? {
        guard let primary = screens.first else { return nil }
        let flipped = CGRect(x: window.minX, y: primary.maxY - window.maxY, width: window.width, height: window.height)
        let areas = screens.map { frame -> CGFloat in
            let overlap = frame.intersection(flipped)
            return overlap.isNull ? 0 : overlap.width * overlap.height
        }
        guard let best = areas.indices.max(by: { areas[$0] < areas[$1] }), areas[best] > 0 else { return nil }
        return best
    }

    private func lift(for geometry: NotchGeometry, on screen: NSScreen, avoiding place: FieldLocator.Place?) -> CGFloat {
        guard geometry.bubble else { return 0 }
        let size = geometry.largestRecording
        let bubble = CGRect(x: geometry.centerX - size.width / 2, y: geometry.floor + 4 + Self.bubbleInset, width: size.width, height: size.height)
        return BubblePlacement.lift(for: bubble, avoiding: place, in: screen.visibleFrame)
    }

    /// Eine Auskunft, die erst nach dem Aufgehen kam. `shown`: für diese Anzeige war sie bestimmt.
    private func makeRoom(for place: FieldLocator.Place?, shown: Int) {
        guard place != nil, generation == shown, case .recording = model.state, let screen = panel.screen else { return }
        moveBubble(to: lift(for: model.geometry, on: screen, avoiding: place))
    }

    /// Steht die Blase schon, gleitet sie an den neuen Platz.
    private func moveBubble(to lift: CGFloat) {
        guard lift != self.lift, model.geometry.bubble else { return }
        self.lift = lift
        // Aus der Geometrie, nicht aus `panel.frame`: Das steckt womöglich noch mitten in der vorigen Bewegung.
        let frame = NSRect(origin: bubbleOrigin(model.geometry), size: Self.canvas)
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return panel.setFrame(frame, display: true) }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().setFrame(frame, display: true)
        }
    }

    private func bubbleOrigin(_ geometry: NotchGeometry) -> CGPoint {
        CGPoint(x: geometry.centerX - Self.canvas.width / 2, y: geometry.floor + 4 + lift)
    }

    private func frame(for geometry: NotchGeometry, on screen: NSScreen) -> NSRect {
        let origin = geometry.bubble
            ? bubbleOrigin(geometry)
            : CGPoint(x: geometry.centerX - Self.canvas.width / 2, y: screen.frame.maxY - Self.canvas.height)
        return NSRect(origin: origin, size: Self.canvas)
    }

    private func stopPreview() {
        previewTimer?.invalidate()
        previewTimer = nil
    }

    private func hide(after seconds: Double) {
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.hide() }
        hideWork = work
        hideDue = .now + seconds
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    /// Die Fläche auf dem Bildschirm – nur dort nimmt das Fenster Klicks an.
    private var activeArea: NSRect {
        let size = model.size
        let frame = panel.frame
        let top = frame.maxY - (model.geometry.hangs(in: model.state) ? model.geometry.barHeight + NotchGeometry.gap : 0)
        let y = model.geometry.bubble ? frame.minY + Self.bubbleInset : top - size.height
        return NSRect(x: frame.midX - size.width / 2, y: y, width: size.width, height: size.height)
    }

    /// Das Fenster ist größer als die Fläche. Klicks nimmt es nur dort an, wo die Fläche ist –
    /// daneben bleibt alles darunter bedienbar. Solange die Maus darauf ist, bleibt das Ergebnis stehen bzw. zeigt die
    /// Meeting-Anzeige ihre Knöpfe.
    private func startMouseTracking() {
        mouseTimer?.invalidate()
        mouseTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self else { return }
            let inside = self.activeArea.contains(NSEvent.mouseLocation)
            if self.panel.ignoresMouseEvents == inside { self.panel.ignoresMouseEvents = !inside }
            guard inside != self.hovering else { return }
            self.hovering = inside
            if self.model.state == .meeting {
                self.model.hovering = inside
            } else if !self.model.copied {
                if inside { self.hideWork?.cancel() } else { self.hide(after: 5) }
            }
        }
        mouseTimer?.tolerance = 0.02
    }

    private func stopMouseTracking() {
        mouseTimer?.invalidate()
        mouseTimer = nil
        hovering = false
        model.hovering = false
        panel.ignoresMouseEvents = true
    }
}

final class OverlayModel: ObservableObject {
    enum State: Equatable {
        case hidden
        case recording(handsFree: Bool)
        case working
        case result(String)
        case message(String)
        /// Der leise Dauerhinweis, solange ein Meeting läuft.
        case meeting

        /// Nur das Ergebnis und die Meeting-Anzeige nehmen Klicks an. Alles andere – vor allem ein Diktat – lässt die
        /// Menüleiste darunter bedienbar.
        var acceptsMouse: Bool {
            switch self {
            case .result, .meeting: return true
            case .hidden, .recording, .working, .message: return false
            }
        }
    }

    @Published var state = State.hidden { didSet { if state != oldValue { fit() } } }
    @Published var levels = [CGFloat](repeating: 0, count: 16)
    @Published var copied = false
    @Published var startedAt = Date.now
    /// Nach dem Ende der Aufnahme bleibt die Zeit stehen.
    @Published private(set) var stoppedAt: Date?
    /// Was schon während der Aufnahme verstanden wurde. Bei jeder neuen Aufnahme leer.
    @Published var liveText = LiveText() { didSet { if liveText != oldValue { follow(liveText) } } }
    /// Davon sichtbar: Es läuft Wort für Wort hinterher.
    @Published private(set) var layout = LiveTextLayout()
    /// Bleibt bis zum Ende der Aufnahme an, auch wenn Whisper alles zurückzieht: Sonst spränge die Fläche auf und zu.
    @Published private(set) var hasText = false
    private var flow = LiveTextFlow()
    private var flowTimer: Timer?
    @Published var geometry = NotchGeometry(nil) { didSet { if geometry != oldValue { fit() } } }
    @Published var light = true
    @Published var meetingRunning = false
    /// Start und Quellen bleiben stehen, bis das nächste Meeting beginnt – so springt die Zeit beim Ausblenden nicht.
    @Published var meetingStart = Date.now
    @Published var meetingSources: MeetingSources = [.microphone, .systemAudio]
    @Published var meetingLevels = MeetingLevels()
    /// Nach dem Einfügen wird abgeschickt.
    @Published var willSend = false { didSet { if willSend != oldValue { fit() } } }
    /// Die Maus steht auf der Meeting-Anzeige: statt der Pegel erscheinen Notiz und Screenshot.
    @Published var hovering = false

    /// Leise Stimmen sollen sichtbar sein, das Rauschen des Raums nicht: gestaucht wie Lautstärke im Ohr, dazu fällt der
    /// Ausschlag langsamer, als er steigt.
    func push(level: Float) {
        let loudness = max(0, (pow(CGFloat(min(1, max(0, level))), 0.45) - 0.12) / 0.88)
        let last = levels.last ?? 0
        levels.removeFirst()
        levels.append(loudness > last ? loudness : last * 0.65 + loudness * 0.35)
    }

    func beginRecording(since start: Date) {
        startedAt = start
        stoppedAt = nil
        levels = Array(repeating: 0, count: levels.count)
        willSend = false
        clearText()
    }

    /// Steht noch der Text des vorigen Diktats da, klappt die Fläche ruhig zu, statt zu springen.
    func clearText() {
        flowTimer?.invalidate()
        flowTimer = nil
        flow = LiveTextFlow()
        withAnimation(Self.growth) {
            layout = LiveTextLayout()
            hasText = false
        }
        liveText = LiveText()
        LiveTextLayout.forgetWidths()
    }

    private static var growth: Animation? {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.9)
    }

    private static var glide: Animation? {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .spring(response: 0.6, dampingFraction: 1)
    }

    func stopClock() { if stoppedAt == nil { stoppedAt = .now } }

    private func follow(_ text: LiveText) {
        flow.aim(at: text)
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { flow.finish() }
        relayout()  // Berichtigungen am Sichtbaren gleich zeigen
        guard flow.isBehind, flowTimer == nil else { return }
        advance()
        let timer = Timer(timeInterval: 0.045, repeats: true) { [weak self] _ in self?.advance() }
        RunLoop.main.add(timer, forMode: .common)
        flowTimer = timer
    }

    private func advance() {
        flow.step()
        relayout()
        guard !flow.isBehind else { return }
        flowTimer?.invalidate()
        flowTimer = nil
    }

    private func relayout() {
        var width = geometry.textWidth(for: state, willSend: willSend)
        // Nach der Aufnahme bleibt der Platz, wie er war: Der Text soll nicht noch einmal verrutschen. Nur eine schmalere
        // Fläche, etwa nach einem Bildschirmwechsel, macht ihn kleiner.
        if case .recording = state {} else if layout.width > 0 { width = min(width, layout.width) }
        let next = LiveTextLayout(flow.visible, after: layout, width: width)
        guard next != layout else { return }
        guard next.scroll != layout.scroll || !hasText else { return layout = next }
        // Worte kommen in Schüben. Die Zeile gleitet deshalb weicher, als die Fläche sich öffnet.
        withAnimation(hasText ? Self.glide : Self.growth) {
            layout = next
            hasText = hasText || !next.places.isEmpty
        }
    }

    /// Neben dem Text steht jetzt etwas anderes: den Platz neu verteilen.
    private func fit() { if showsText { relayout() } }

    /// Zeigt der Zustand gerade Live-Text?
    var showsText: Bool {
        switch state {
        case .recording, .working: return hasText
        case .hidden, .result, .message, .meeting: return false
        }
    }

    /// So groß ist die Fläche.
    var size: CGSize { geometry.size(for: state, text: showsText) }

    /// Wohin die Anzeige zurückkehrt, wenn nichts anderes zu zeigen ist.
    var resting: State { meetingRunning ? .meeting : .hidden }
}

struct NotchGeometry: Equatable {
    var hasNotch = false
    var notchWidth: CGFloat = 0
    var barHeight: CGFloat = 32  // Höhe der Notch bzw. der Menüleiste
    var centerX: CGFloat = 0
    /// Als Blase über dem Dock statt oben an der Notch.
    var bubble = false
    /// Schwebt als eigene Fläche unter Notch und Menüleiste, statt aus der Notch zu wachsen: so die helle Anzeige.
    var hanging = false
    /// Unterkante des nutzbaren Bereichs (über dem Dock).
    var floor: CGFloat = 0
    /// Abstand der schwebenden Fläche zur Menüleiste.
    static let gap: CGFloat = 8

    /// Nur der Dauerhinweis beim Meeting steht auch hell neben der Kamera: Darunter läge er eine Stunde lang auf Tabs und
    /// Symbolleisten.
    func hangs(in state: OverlayModel.State) -> Bool { hanging && state != .meeting }

    init(_ screen: NSScreen?, style: OverlayStyle = .automatic, light: Bool = false) {
        guard let screen else { return }
        if screen.safeAreaInsets.top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            hasNotch = true
            notchWidth = right.minX - left.maxX
            barHeight = screen.safeAreaInsets.top
            centerX = (left.maxX + right.minX) / 2
        } else {
            barHeight = max(28, screen.frame.maxY - screen.visibleFrame.maxY)
            centerX = screen.frame.midX
        }
        bubble = style == .bubble || (style == .automatic && !hasNotch)
        if bubble {
            centerX = screen.visibleFrame.midX
            floor = screen.visibleFrame.minY
            barHeight = 0  // geht die Blase nichts an; sonst spränge sie, wenn sich mittendrin nur die Menüleiste ändert
        }
        hanging = light && !bubble
    }

    /// Die freie Fläche ist eine einzige Zeile: Zeichen, Stimme oder Text, Zeit.
    static let rowHeight: CGFloat = 44
    /// Die höchste freie Fläche, das wartende Ergebnis.
    static let tallest: CGFloat = 84
    private static let compactWidth: CGFloat = 176
    /// Mit Live-Text, an der Notch ohne die nach außen gebogenen Ecken.
    private static let openWidth: CGFloat = 540
    /// Zeichen in der freien Fläche: größer als in der schmalen Leiste neben der Kamera.
    static let signScale: CGFloat = 1.25
    static let spacing: CGFloat = 11
    /// Platz neben der Kamera, je Seite.
    static let wing: CGFloat = 96  // links passt „1:02:03“, ohne unter die Kamera zu laufen

    /// Die größte Fläche während einer Aufnahme – so viel Platz muss über dem Dock frei sein.
    var largestRecording: CGSize { size(for: .recording(handsFree: true), text: true) }

    /// Was in der Zeile für den Live-Text bleibt. Dunkel an der Notch steht er unter der Leiste, allein mit „⌥ beendet“.
    func textWidth(for state: OverlayModel.State, willSend: Bool = false) -> CGFloat {
        var width = Self.openWidth - 40 - 6  // 6: etwas Luft hinter dem letzten Wort
        if case .recording(handsFree: true) = state { width -= OverlayView.finishHintWidth + Self.spacing }
        guard bubble || hanging else { return width }
        width -= LiveSign.size(Self.signScale).width + 2 * Self.spacing + 36  // 36: „10:23“
        if willSend { width -= 12 + Self.spacing }
        return width
    }

    /// `text`: mit Live-Text.
    func size(for state: OverlayModel.State, text: Bool = false) -> CGSize {
        if bubble || hangs(in: state) {
            switch state {
            case .hidden: return CGSize(width: Self.compactWidth, height: Self.rowHeight)
            case .recording, .working:
                guard !text else { return CGSize(width: Self.openWidth, height: Self.rowHeight) }
                var width = Self.compactWidth
                if case .recording(handsFree: true) = state { width += OverlayView.finishHintWidth + 14 }
                return CGSize(width: width, height: Self.rowHeight)
            case .meeting: return CGSize(width: 170, height: 32)  // Platz für „1:02:03“ neben Notiz und Screenshot
            case .message: return CGSize(width: 380, height: 54)
            case .result: return CGSize(width: 500, height: Self.tallest)
            }
        }
        let compact = CGSize(width: (hasNotch ? notchWidth : 70) + 2 * Self.wing + 2 * NotchShape.ear, height: barHeight)
        switch state {
        case .hidden: return hasNotch ? CGSize(width: notchWidth, height: barHeight) : CGSize(width: compact.width, height: 0)
        case .recording, .working:
            guard text else { return compact }
            return CGSize(width: max(compact.width, Self.openWidth + 2 * NotchShape.ear), height: barHeight + 4 + LiveTextLayout.lineHeight + 14)
        case .meeting: return compact
        case .message: return CGSize(width: max(compact.width, 380), height: barHeight + 42)
        case .result: return CGSize(width: max(compact.width, 500), height: barHeight + 80)
        }
    }
}

/// Darf über die Menüleiste bis an den Bildschirmrand.
private final class EdgePanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override var canBecomeKey: Bool { false }
}

/// Der Kopieren-Knopf reagiert schon beim ersten Klick, ohne Steno nach vorn zu holen.
private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// MARK: - Form

/// Fläche mit nach außen gebogenen oberen Ecken – dadurch wirkt sie wie aus der Notch gewachsen.
struct NotchShape: Shape {
    static let ear: CGFloat = 9
    var width: CGFloat
    var height: CGFloat
    var cornerRadius: CGFloat

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, CGFloat> {
        get { AnimatablePair(AnimatablePair(width, height), cornerRadius) }
        set { (width, height, cornerRadius) = (newValue.first.first, newValue.first.second, newValue.second) }
    }

    func path(in rect: CGRect) -> Path {
        let w = max(width, 1), h = max(height, 0)
        let left = rect.midX - w / 2, right = left + w
        let ear = min(Self.ear, h / 2, w / 4)
        let r = max(0, min(cornerRadius, h - ear, (w - 2 * ear) / 2))
        var path = Path()
        path.move(to: CGPoint(x: left, y: 0))
        path.addQuadCurve(to: CGPoint(x: left + ear, y: ear), control: CGPoint(x: left + ear, y: 0))
        path.addLine(to: CGPoint(x: left + ear, y: h - r))
        path.addQuadCurve(to: CGPoint(x: left + ear + r, y: h), control: CGPoint(x: left + ear, y: h))
        path.addLine(to: CGPoint(x: right - ear - r, y: h))
        path.addQuadCurve(to: CGPoint(x: right - ear, y: h - r), control: CGPoint(x: right - ear, y: h))
        path.addLine(to: CGPoint(x: right - ear, y: ear))
        path.addQuadCurve(to: CGPoint(x: right, y: 0), control: CGPoint(x: right - ear, y: 0))
        path.closeSubpath()
        return path
    }
}

// MARK: - Inhalt

struct OverlayView: View {
    @ObservedObject var model: OverlayModel
    weak var overlay: NotchOverlay?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var size: CGSize { model.size }
    private var expanded: Bool {
        switch model.state {
        case .result, .message: return true
        case .recording, .working: return model.showsText
        case .hidden, .meeting: return false
        }
    }

    /// „⌥ beendet“: Freihändig weiß man sonst nicht, wie es aufhört.
    private static var finishHint: String { L("%@ beendet", Settings.hotKey.symbol) }
    static var finishHintWidth: CGFloat {
        ceil((finishHint as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium)]).width)
    }

    var body: some View {
        Group {
            if model.geometry.bubble {
                floating
            } else if model.geometry.hanging {
                ZStack(alignment: .top) {
                    if model.meetingRunning { meetingBar.transition(.opacity.combined(with: .scale(scale: 0.8, anchor: .top))) }
                    floating
                }
            } else {
                notch
            }
        }
        .environment(\.colorScheme, model.light ? .light : .dark)
    }

    /// Beim Ausblenden geht der Inhalt voraus: Sonst schnitte die schrumpfende Fläche den Text seitlich an.
    private static let contents = AnyTransition.asymmetric(insertion: .opacity, removal: .opacity.animation(.easeOut(duration: 0.09)))

    // MARK: An der Notch, dunkel

    private var notch: some View {
        ZStack(alignment: .top) {
            // Eine Fläche für alle Zustände: Nur so wächst sie, statt überzublenden. In Höhe der Leiste ist sie immer schwarz.
            OverlayGlass(shape: NotchShape(width: size.width, height: size.height, cornerRadius: expanded ? 22 : 12),
                         solid: model.geometry.barHeight, lifted: expanded)

            // Beim Aufziehen ist der Text schon in voller Breite gesetzt: Zu sehen ist er nur, wo schon Fläche ist.
            ZStack(alignment: .top) {
                if model.state != .hidden {
                    VStack(alignment: .leading, spacing: 0) {
                        wings
                        if model.showsText {
                            HStack(spacing: NotchGeometry.spacing) {
                                LiveTextView(layout: model.layout).frame(maxWidth: .infinity, alignment: .leading)
                                howToFinish
                            }
                            .padding(.top, 4).padding(.horizontal, 12).transition(.opacity)
                        } else if expanded {
                            // Unter der Leiste mittig, statt oben zu kleben.
                            detail.frame(maxHeight: .infinity).transition(.opacity.combined(with: .move(edge: .top)))
                        }
                    }
                    .frame(width: size.width - 2 * NotchShape.ear - 16, height: size.height, alignment: .topLeading)
                    .geometryGroup()  // Neues kommt mit der wachsenden Fläche mit, statt schon am Ziel zu stehen
                    .foregroundStyle(Theme.onGlass)
                    .transition(Self.contents)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .clipShape(NotchShape(width: size.width, height: size.height, cornerRadius: expanded ? 22 : 12))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // Ein Klick irgendwo auf die Fläche öffnet die Notiz – außerhalb davon kommen ohnehin keine Klicks an.
        .contentShape(NotchShape(width: size.width, height: size.height, cornerRadius: 12))
        .onTapGesture { overlay?.openNote() }
    }

    /// Links und rechts der Kamera.
    private var wings: some View {
        HStack(spacing: 0) {
            leading.frame(maxWidth: .infinity, alignment: .leading)
            Color.clear.frame(width: model.geometry.hasNotch ? model.geometry.notchWidth : 20)
            trailing.frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 12)  // bündig mit dem Text darunter
        .frame(height: model.geometry.barHeight)
    }

    // MARK: An der Notch, hell

    /// Der Dauerhinweis beim Meeting fasst die Kamera ein. Ein Diktat schwebt darunter, er bleibt stehen.
    private var meetingBar: some View {
        let size = model.geometry.size(for: .meeting)
        let shape = NotchShape(width: size.width, height: size.height, cornerRadius: 12)
        return ZStack(alignment: .top) {
            OverlayGlass(shape: shape)
            HStack(spacing: 0) {
                meetingClock.frame(maxWidth: .infinity, alignment: .leading)
                Color.clear.frame(width: model.geometry.hasNotch ? model.geometry.notchWidth : 20)
                meetingControls.frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.horizontal, 12)
            .frame(width: size.width - 2 * NotchShape.ear - 16, height: size.height)
            .foregroundStyle(Theme.onGlass)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .contentShape(shape)
        .onTapGesture { overlay?.openNote() }
    }

    // MARK: Als freie Fläche: Blase über dem Dock oder unter der Kamera

    private var floating: some View {
        // Unter der Kamera ruht die Oberkante, über dem Dock die Unterkante.
        let hanging = model.geometry.hanging
        let visible = hanging ? model.geometry.hangs(in: model.state) && model.state != .hidden : model.state != .hidden
        let size = visible || !hanging ? self.size : model.geometry.size(for: .hidden)
        let edge: Alignment = hanging ? .top : .bottom
        // Bei halber Höhe als Radius sauber rund – „continuous“ zeichnet dort feine Striche an den Enden.
        let row = !expanded || model.showsText
        let shape = RoundedRectangle(cornerRadius: row ? size.height / 2 : 20, style: row ? .circular : .continuous)
        return ZStack(alignment: edge) {
            OverlayGlass(shape: shape).frame(width: size.width, height: size.height)  // bleibt stehen: ein- und ausgeblendet wird das Ganze
            // Der Inhalt hängt an der ruhenden Kante und ist nur zu sehen, wo schon Fläche ist.
            ZStack(alignment: edge) {
                if visible { floatingContent(size).foregroundStyle(Theme.onGlass).transition(Self.contents) }
            }
            .frame(width: size.width, height: NotchGeometry.tallest, alignment: edge)
            .geometryGroup()
            .mask(alignment: edge) { shape.frame(width: size.width, height: size.height) }
        }
        .frame(width: size.width, height: size.height, alignment: edge)
        .contentShape(shape)
        .onTapGesture { overlay?.openNote() }
        .opacity(visible ? 1 : 0)
        .scaleEffect(visible ? 1 : hanging ? 0.8 : 0.9, anchor: hanging ? .top : .bottom)
        // Kommt hinter der Kamera hervor und verschwindet wieder dort.
        .offset(y: hanging && !visible && !reduceMotion ? -NotchGeometry.gap - size.height : 0)
        .padding(hanging ? .top : .bottom, hanging ? model.geometry.barHeight + NotchGeometry.gap : NotchOverlay.bubbleInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: edge)
    }

    @ViewBuilder private func floatingContent(_ size: CGSize) -> some View {
        switch model.state {
        case .recording, .working:
            HStack(spacing: NotchGeometry.spacing) {
                LiveSign(mode: model.state == .working ? .working : .recording, scale: NotchGeometry.signScale,
                         level: model.showsText ? model.levels.last : nil)
                    .fixedSize()
                    .geometryGroup()
                    .accessibilityHidden(true)
                // Sobald etwas verstanden ist, steht der Text an der Stelle der Linie; die Stimme zeigt dann der Punkt.
                if model.showsText {
                    // Füllt die Zeile selbst; ein Spacer daneben brächte einen Abstand mehr, als `textWidth` vorsieht.
                    LiveTextView(layout: model.layout).frame(maxWidth: .infinity, alignment: .leading).transition(.opacity)
                } else {
                    VoiceTrace(level: model.levels.last ?? 0, active: model.state != .working, pen: 1.8).frame(width: 46, height: 22)
                        .geometryGroup()
                        .accessibilityHidden(true)
                        .transition(Self.contents)  // ist weg, bevor der Text an ihre Stelle kommt
                }
                if !model.showsText, model.state == .recording(handsFree: true) { Spacer(minLength: 0) }  // sonst mittig
                if model.willSend { sendMark }
                howToFinish
                clock.offset(y: model.showsText ? 2 : 0)  // auf der Grundlinie des Textes
            }
            .padding(.horizontal, model.showsText ? 20 : 16)
            .frame(width: size.width, height: size.height)
        case .meeting:
            HStack(spacing: 10) {
                meetingClock
                Spacer(minLength: 8)
                meetingControls
            }
            .padding(.horizontal, 14)
            .frame(width: size.width, height: size.height)
        case .message(let text):
            Text(text).font(.system(size: 12.5, weight: .medium)).lineLimit(2).multilineTextAlignment(.center)
                .padding(.horizontal, 20)
                .frame(width: size.width, height: size.height)
        case .result:
            detail.frame(width: size.width, height: size.height)
        case .hidden:
            EmptyView()
        }
    }

    // MARK: Bausteine

    @ViewBuilder private var leading: some View {
        switch model.state {
        case .recording, .working:
            HStack(spacing: 7) {
                sign
                voice.frame(width: 34)
            }
        case .meeting: meetingClock
        case .hidden, .message, .result: EmptyView()
        }
    }

    @ViewBuilder private var trailing: some View {
        switch model.state {
        case .recording, .working:
            HStack(spacing: 7) {
                if model.willSend { sendMark }
                if model.state == .recording(handsFree: true) {
                    Image(systemName: "lock.fill").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(Theme.onGlassQuiet)
                        .accessibilityLabel(L("Freihändig"))
                }
                clock
            }
        case .meeting: meetingControls
        case .hidden, .message, .result: EmptyView()
        }
    }

    @ViewBuilder private var howToFinish: some View {
        if case .recording(handsFree: true) = model.state {
            Text(Self.finishHint).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.onGlassQuiet).fixedSize()
                .offset(y: model.showsText ? 2 : 0)
                .transition(.opacity)
        }
    }

    private var sign: some View {
        LiveSign(mode: model.state == .working ? .working : .recording).fixedSize()
            .geometryGroup()  // Wächst die Anzeige, wandert es als Ganzes mit
            .accessibilityHidden(true)
    }

    private var voice: some View {
        VoiceTrace(level: model.levels.last ?? 0, active: model.state != .working).frame(height: 18)
            .geometryGroup()
            .accessibilityHidden(true)
    }

    private var meetingClock: some View {
        HStack(spacing: 4) {
            // Schwebt unter der Leiste gerade ein Diktat, trägt nur das den roten Punkt.
            LiveSign(mode: model.state == .meeting ? .recording : .resting).fixedSize().accessibilityHidden(true)
            Elapsed(since: model.meetingStart)
        }
    }

    /// Beide Stimmen, unter der Maus Notiz und Screenshot.
    private var meetingControls: some View {
        ZStack(alignment: .trailing) {
            if model.hovering {
                meetingButtons.transition(.opacity.combined(with: .scale(scale: 0.8, anchor: .trailing)))
            } else {
                MeetingVoices(levels: model.meetingLevels, sources: model.meetingSources).transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: model.hovering)
    }

    private var clock: some View {
        Elapsed(since: model.startedAt, until: model.stoppedAt)
    }

    /// Danach wird abgeschickt.
    private var sendMark: some View {
        Image(systemName: "return").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.onGlass.opacity(0.85))
    }

    private var meetingButtons: some View {
        HStack(spacing: 3) {
            MeetingButton(symbol: "square.and.pencil", label: L("Notiz")) { overlay?.openNote() }
            MeetingButton(symbol: "camera.viewfinder", label: L("Screenshot")) { overlay?.takeScreenshot() }
        }
    }

    @ViewBuilder private var detail: some View {
        switch model.state {
        case .message(let text):
            Text(text)
                .font(.system(size: 12.5, weight: .medium))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 8)
                .padding(.bottom, 6)
        case .result(let text):
            HStack(spacing: 12) {
                Text(text)
                    .font(.system(size: 14, design: .serif))
                    .lineSpacing(1)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button { overlay?.copyResult() } label: {
                    Label(model.copied ? L("Kopiert") : L("Kopieren"), systemImage: model.copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11.5, weight: .semibold))
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(Theme.onGlass.opacity(model.copied ? 0.22 : 0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                Button { overlay?.hide() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .frame(width: 24, height: 24)
                        .background(Theme.onGlass.opacity(0.1), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(L("Schließen"))
                .accessibilityLabel(L("Schließen"))
            }
            .padding(model.geometry.bubble || model.geometry.hanging ? EdgeInsets(top: 12, leading: 20, bottom: 12, trailing: 14)
                                           : EdgeInsets(top: 0, leading: 10, bottom: 8, trailing: 8))
        default:
            EmptyView()
        }
    }
}

struct Elapsed: View {
    let since: Date
    var until: Date?

    var body: some View {
        TimelineView(.periodic(from: since, by: 1)) { context in
            Text(MeetingMarkdown.timestamp(max(0, (until ?? context.date).timeIntervalSince(since))))
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(Theme.onGlass.opacity(0.85))
                .lineLimit(1)
                .fixedSize()  // lieber knapp am Rand als umbrochen
        }
    }
}

/// Kleiner runder Knopf auf der Meeting-Anzeige; hebt sich unter der Maus leicht ab.
private struct MeetingButton: View {
    let symbol: String
    let label: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 20, height: 20)
                .background(Theme.onGlass.opacity(hovering ? 0.2 : 0.1), in: Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

/// Zwei feine Linien: oben du, unten die anderen. Eine Quelle, die nicht läuft, bekommt keine.
private struct MeetingVoices: View {
    let levels: MeetingLevels
    let sources: MeetingSources

    var body: some View {
        VStack(spacing: 1) {
            if sources.contains(.microphone) { VoiceTrace(level: CGFloat(levels.you)).frame(width: 34, height: 10) }
            if sources.contains(.systemAudio) { VoiceTrace(level: CGFloat(levels.others), shift: 2.4).frame(width: 34, height: 10) }
        }
        .accessibilityHidden(true)
    }
}
