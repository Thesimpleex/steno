import AppKit

/// Das Zeichen als Menüleisten-Symbol. Beim Aufnehmen steht rechts oben ein Punkt.
enum Glyph {
    static let idle = draw(recording: false)
    static let recording = draw(recording: true)

    private static func draw(recording: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 19, height: 18), flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.setFillColor(.black)
            context.addPath(Mark.small.fitted(in: rect.insetBy(dx: 0.25, dy: 1), flipped: true))
            context.fillPath()
            if recording { context.fillEllipse(in: CGRect(x: rect.maxX - 6.5, y: rect.maxY - 6.25, width: 6, height: 6)) }
            return true
        }
        image.isTemplate = true
        return image
    }
}
