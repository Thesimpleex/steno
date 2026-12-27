import AppKit
import SwiftUI

// Das Zeichen und die Stimme in der Aufnahme-Anzeige. Beides bewegt Core Animation: Mit SwiftUI müsste die App jedes Bild
// selbst rechnen – ausgerechnet während Whisper den Prozessor braucht.

/// Das Zeichen von Steno, klein. Bei der Aufnahme trägt es den roten Punkt wie in der Menüleiste; beim Umwandeln schreibt es
/// sich einmal durch und atmet danach leise, falls es länger dauert.
struct LiveSign: NSViewRepresentable {
    /// `resting`: ohne Punkt, wenn gleich daneben schon eine Aufnahme angezeigt wird.
    enum Mode { case recording, resting, working }

    let mode: Mode
    var scale: CGFloat = 1
    /// Lautstärke von 0 bis 1: Der Punkt schwingt mit, wo neben dem Zeichen kein Platz für die Stimme ist.
    var level: CGFloat?

    static func size(_ scale: CGFloat) -> CGSize { CGSize(width: 23 * scale, height: 18 * scale) }

    func makeNSView(context: Context) -> SignView { SignView(scale: scale) }

    func updateNSView(_ view: SignView, context: Context) {
        let still = context.environment.accessibilityReduceMotion
        view.show(mode, still: still, dark: context.environment.colorScheme == .dark)
        view.swing(still ? nil : level)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: SignView, context: Context) -> CGSize? { Self.size(scale) }
}

final class SignView: NSView {
    private static let duration = 0.9
    private let sign = CAShapeLayer(), written = CALayer(), dot = CALayer()
    private var shown: (mode: LiveSign.Mode, still: Bool, dark: Bool)?

    init(scale: CGFloat) {
        super.init(frame: CGRect(origin: .zero, size: LiveSign.size(scale)))
        wantsLayer = true
        setAccessibilityElement(false)
        // Rechts oben ist Platz für den Punkt; das Zeichen steht unten links.
        let box = CGRect(x: 0, y: 0, width: 20.5 * scale, height: 17 * scale)
        sign.path = Mark.small.fitted(in: box, flipped: true)
        for piece in Mark.smallPieces {
            let ink = CAShapeLayer(), pen = CAShapeLayer()
            ink.path = piece.ink.fitted(in: box, flipped: true)
            pen.path = piece.stroke.fitted(in: box, flipped: true)
            pen.lineWidth = piece.strokeWidth * min(box.width / piece.stroke.size.width, box.height / piece.stroke.size.height)
            pen.lineCap = .round
            pen.lineJoin = .round
            pen.fillColor = nil
            pen.strokeColor = .black
            ink.mask = pen
            written.addSublayer(ink)
        }
        dot.frame = CGRect(x: 17.5 * scale, y: 12.5 * scale, width: 5.5 * scale, height: 5.5 * scale)
        dot.cornerRadius = 2.75 * scale
        [sign, written, dot].forEach { layer?.addSublayer($0) }
    }

    required init?(coder: NSCoder) { fatalError("nur aus dem Code") }

    func show(_ mode: LiveSign.Mode, still: Bool, dark: Bool) {
        guard shown == nil || shown! != (mode, still, dark) else { return }
        let restart = shown?.mode != mode || shown?.still != still
        shown = (mode, still, dark)
        let writes = mode == .working && !still
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let ink = Theme.onGlass.cgColor(dark: dark)
        sign.fillColor = ink
        sign.opacity = writes ? 0.25 : 1
        written.isHidden = !writes
        written.sublayers?.forEach { ($0 as? CAShapeLayer)?.fillColor = ink }
        dot.backgroundColor = Theme.accentOnGlass.cgColor(dark: dark)
        dot.isHidden = mode != .recording
        CATransaction.commit()
        guard restart else { return }
        written.removeAllAnimations()
        if writes { write() }
    }

    func swing(_ level: CGFloat?) {
        let size = level.map { 0.85 + 0.3 * $0 } ?? 1
        guard dot.transform.m11 != size else { return }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.12)
        dot.transform = CATransform3DMakeScale(size, size, 1)
        CATransaction.commit()
    }

    private func write() {
        let now = written.convertTime(CACurrentMediaTime(), from: nil)
        for (layer, piece) in zip(written.sublayers ?? [], Mark.smallPieces) {
            let stroke = CABasicAnimation(keyPath: "strokeEnd")
            stroke.fromValue = 0
            stroke.toValue = 1
            stroke.beginTime = now + Self.duration * piece.range.lowerBound
            stroke.duration = Self.duration * (piece.range.upperBound - piece.range.lowerBound)
            stroke.fillMode = .both
            stroke.isRemovedOnCompletion = false
            layer.mask?.add(stroke, forKey: "write")
        }
        let breath = CABasicAnimation(keyPath: "opacity")
        breath.fromValue = 1
        breath.toValue = 0.45
        breath.beginTime = now + Self.duration + 0.5
        breath.duration = 0.8
        breath.autoreverses = true
        breath.repeatCount = .infinity
        breath.isRemovedOnCompletion = false
        breath.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        written.add(breath, forKey: "breath")
    }

    /// Auf dem Bildschirm zeichnen die Ebenen. Beim Abfotografieren (DevTools) fehlen sie, dort malt die Ansicht selbst.
    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current, !context.isDrawingToScreen, let path = sign.path, let ink = sign.fillColor else { return }
        context.cgContext.addPath(path)
        context.cgContext.setFillColor(ink)
        context.cgContext.fillPath()
        guard !dot.isHidden, let red = dot.backgroundColor else { return }
        context.cgContext.setFillColor(red)
        context.cgContext.fillEllipse(in: dot.frame)
    }
}

/// Die Stimme als feine Linie, wie auf der Startseite: Sie schwingt mit der Lautstärke und liegt in Pausen ruhig da.
struct VoiceTrace: NSViewRepresentable {
    /// 0 bis 1.
    let level: CGFloat
    var active = true
    var color = Theme.onGlass
    /// Versetzt die Welle, damit zwei Linien übereinander nicht im Gleichschritt schwingen.
    var shift: CGFloat = 0
    var pen: CGFloat = 1.5

    func makeNSView(context: Context) -> TraceView { TraceView(phase: shift, pen: pen) }

    func updateNSView(_ view: TraceView, context: Context) {
        view.show(level: level, active: active, still: context.environment.accessibilityReduceMotion,
                  color: color.cgColor(dark: context.environment.colorScheme == .dark))
    }
}

final class TraceView: NSView {
    private let line = CAShapeLayer()
    private var level: CGFloat = 0, phase: CGFloat
    private var active = true, still = false

    init(phase: CGFloat, pen: CGFloat) {
        self.phase = phase
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(false)
        line.fillColor = nil
        line.lineWidth = pen
        line.lineCap = .round
        line.lineJoin = .round
        layer?.addSublayer(line)
    }

    required init?(coder: NSCoder) { fatalError("nur aus dem Code") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        line.frame = bounds
        line.path = path
        CATransaction.commit()
    }

    func show(level: CGFloat, active: Bool, still: Bool, color: CGColor) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        line.strokeColor = color
        line.opacity = active ? 1 : 0.35
        let changed = level != self.level || active != self.active || still != self.still
        (self.level, self.active, self.still) = (min(1, max(0, level)), active, still)
        if changed {
            if !still { phase += 0.8 }
            let from = line.presentation()?.path ?? line.path
            line.path = path
            if !still, from != nil, !bounds.isEmpty {
                let move = CABasicAnimation(keyPath: "path")
                move.fromValue = from
                move.duration = 0.12  // etwa der Abstand zweier Messwerte: So geht eine Bewegung in die nächste über
                line.add(move, forKey: "path")
            }
        }
        CATransaction.commit()
    }

    /// Immer gleich viele Punkte, damit Core Animation von einer Form in die andere überblenden kann.
    private var path: CGPath {
        let swing = !active ? 0 : still ? 0.35 : 0.06 + 0.94 * level
        let path = CGMutablePath(), inset = line.lineWidth / 2, width = bounds.width - 2 * inset
        guard width > 0 else { return path }
        path.move(to: CGPoint(x: inset, y: bounds.midY))
        let steps = 48
        for step in 1...steps {
            let share = CGFloat(step) / CGFloat(steps), x = share * width
            let wave = sin(x * 0.42 - phase) * 0.7 + sin(x * 0.19 - phase * 0.6 + 1) * 0.3
            path.addLine(to: CGPoint(x: inset + x, y: bounds.midY + pow(sin(.pi * share), 2) * wave * swing * (bounds.height / 2 - inset)))
        }
        return path
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current, !context.isDrawingToScreen, let color = line.strokeColor else { return }
        context.cgContext.addPath(path)
        context.cgContext.setStrokeColor(color.copy(alpha: color.alpha * CGFloat(line.opacity)) ?? color)
        context.cgContext.setLineWidth(line.lineWidth)
        context.cgContext.setLineCap(.round)
        context.cgContext.setLineJoin(.round)
        context.cgContext.strokePath()
    }
}

extension Color {
    /// Für Ebenen, die kein Farbschema kennen.
    func cgColor(dark: Bool) -> CGColor {
        var color = CGColor.black
        NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance { color = NSColor(self).cgColor }
        return color
    }
}
