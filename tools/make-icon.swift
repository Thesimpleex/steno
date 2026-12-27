// Zeichnet App-Symbol und Logo-Dateien aus den Umrissen in Sources/Steno/Mark.swift.
// Aufruf (im Projektordner):
//   swiftc -parse-as-library Sources/Steno/Mark.swift tools/make-icon.swift -o build/make-icon
//   build/make-icon build/AppIcon.iconset && iconutil -c icns build/AppIcon.iconset -o Resources/AppIcon.icns
//   build/make-icon --logo build/logo      (SVG und PNG für Webseite, README und Vorschaubilder)
import AppKit

private let ink = NSColor(srgbRed: 0.094, green: 0.086, blue: 0.082, alpha: 1)
private let paper = NSColor(srgbRed: 0.980, green: 0.972, blue: 0.953, alpha: 1)

@main
enum MakeIcon {
    static func main() throws {
        let arguments = CommandLine.arguments
        if arguments.count == 3, arguments[1] == "--logo" { return try logo(to: folder(arguments[2])) }
        guard arguments.count == 2 else { return print("Aufruf: make-icon <ausgabe.iconset> | --logo <ordner>") }
        let out = try folder(arguments[1])
        for base in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let name = "icon_\(base)x\(base)" + (scale == 2 ? "@2x" : "") + ".png"
                try icon(points: base, pixels: base * scale).write(to: out.appendingPathComponent(name))
            }
        }
    }

    static func folder(_ path: String) throws -> URL {
        let url = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: App-Symbol

    /// Superellipse (n = 5) – die „kontinuierliche“ Ecke von Apple-Icons.
    static func squircle(_ r: CGRect) -> CGPath {
        let path = CGMutablePath()
        let n: CGFloat = 5, steps = 720
        for i in 0...steps {
            let t = CGFloat(i) / CGFloat(steps) * 2 * .pi
            let x = pow(abs(cos(t)), 2 / n) * (cos(t) < 0 ? -1 : 1), y = pow(abs(sin(t)), 2 / n) * (sin(t) < 0 ? -1 : 1)
            let p = CGPoint(x: r.midX + x * r.width / 2, y: r.midY + y * r.height / 2)
            i == 0 ? path.move(to: p) : path.addLine(to: p)
        }
        path.closeSubpath()
        return path
    }

    static func gradient(_ colors: [NSColor], _ stops: [CGFloat]) -> CGGradient {
        CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: colors.map(\.cgColor) as CFArray, locations: stops)!
    }

    /// Helles Zeichen auf warmem Schwarz. Licht kommt von oben: Die Fläche ist dort heller, das Zeichen wirft einen Hauch Schatten.
    static func icon(points: Int, pixels: Int) -> Data {
        bitmap(width: pixels, height: pixels) { ctx in
            ctx.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
            let body = CGRect(x: 100, y: 100, width: 824, height: 824), shape = squircle(body)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -12 * CGFloat(pixels) / 1024), blur: 28 * CGFloat(pixels) / 1024,
                          color: NSColor.black.withAlphaComponent(0.35).cgColor)
            ctx.addPath(shape); ctx.setFillColor(ink.cgColor); ctx.fillPath()
            ctx.restoreGState()

            ctx.saveGState()
            ctx.addPath(shape); ctx.clip()
            ctx.drawLinearGradient(gradient([NSColor(srgbRed: 0.205, green: 0.192, blue: 0.180, alpha: 1), ink,
                                             NSColor(srgbRed: 0.050, green: 0.046, blue: 0.043, alpha: 1)], [0, 0.55, 1]),
                                   start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
            // Feine Lichtkante, nach unten auslaufend.
            ctx.addPath(shape); ctx.setLineWidth(7); ctx.replacePathWithStrokedPath(); ctx.clip()
            ctx.drawLinearGradient(gradient([NSColor(white: 1, alpha: 0.30), NSColor(white: 1, alpha: 0.05)], [0, 1]),
                                   start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 300), options: [.drawsAfterEndLocation])
            ctx.restoreGState()

            let tiny = points <= 32
            let width: CGFloat = pixels <= 16 ? 700 : tiny ? 620 : 540
            let mark = (tiny ? Mark.small : Mark.ink).fitted(in: CGRect(x: 512 - width / 2, y: 512 - width / 2, width: width, height: width),
                                                             flipped: true)
            if !tiny {
                ctx.saveGState()
                ctx.setShadow(offset: CGSize(width: 0, height: -10 * CGFloat(pixels) / 1024), blur: 22 * CGFloat(pixels) / 1024,
                              color: NSColor.black.withAlphaComponent(0.55).cgColor)
                ctx.addPath(mark); ctx.setFillColor(paper.cgColor); ctx.fillPath()
                ctx.restoreGState()
            }
            ctx.addPath(mark); ctx.clip()
            let box = mark.boundingBoxOfPath
            ctx.drawLinearGradient(gradient([.white, NSColor(srgbRed: 0.918, green: 0.902, blue: 0.870, alpha: 1)], [0, 1]),
                                   start: CGPoint(x: 512, y: box.maxY), end: CGPoint(x: 512, y: box.minY), options: [])
        }
    }

    static func bitmap(width: Int, height: Int, draw: (CGContext) -> Void) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        draw(NSGraphicsContext(bitmapImageRep: rep)!.cgContext)
        return rep.representation(using: .png, properties: [:])!
    }

    // MARK: Logo-Dateien

    /// Teile eines Logos: Umriss, Lage und Maßstab, in einem Feld mit y nach unten.
    typealias Part = (outline: Mark.Outline, x: CGFloat, y: CGFloat, scale: CGFloat)

    static func logo(to out: URL) throws {
        let sign: [Part] = [(Mark.ink, 0, 0, 1)]
        let word: [Part] = [(Mark.word, 0, 0, 1)]
        // Das Zeichen steht auf der Grundlinie des Schriftzugs und ist etwas höher als das S.
        let height = Mark.word.size.height * 1.14, scale = height / Mark.ink.size.height, width = Mark.ink.size.width * scale
        let both: [Part] = [(Mark.ink, 0, 0, scale), (Mark.word, width + 26, height * 0.965 - Mark.wordBaseline, 1)]
        try write("steno-zeichen", sign, Mark.ink.size, heights: [256, 1024], to: out)
        try write("steno-schriftzug", word, Mark.word.size, heights: [128, 512], to: out)
        try write("steno-logo", both, CGSize(width: width + 26 + Mark.word.size.width, height: max(height, height * 0.965 + 1.4)),
                  heights: [128, 512], to: out)
        for pixels in [180, 512, 1024] {
            try icon(points: pixels, pixels: pixels).write(to: out.appendingPathComponent("steno-app-symbol-\(pixels).png"))
        }
        let s = Mark.small.size, pad = (100 - s.height) / 2
        try """
            <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><style>path{fill:#181615}@media(prefers-color-scheme:dark){path{fill:#faf8f3}}</style>\
            <path transform="translate(0 \(number(pad)))" d="\(Mark.small.svg)"/></svg>
            """.write(to: out.appendingPathComponent("favicon.svg"), atomically: true, encoding: .utf8)
        for pixels in [16, 32, 48] {
            try icon(points: 16, pixels: pixels).write(to: out.appendingPathComponent("favicon-\(pixels).png"))
        }
    }

    static func number(_ value: CGFloat) -> String { String(format: "%.2f", value) }

    static func write(_ name: String, _ parts: [Part], _ size: CGSize, heights: [Int], to out: URL) throws {
        for (suffix, color, hex) in [("", ink, "#181615"), ("-hell", paper, "#faf8f3")] {
            let paths = parts.map {
                "<path transform=\"translate(\(number($0.x)) \(number($0.y))) scale(\(String(format: "%.4f", $0.scale)))\" d=\"\($0.outline.svg)\"/>"
            }.joined()
            try "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 \(number(size.width)) \(number(size.height))\" fill=\"\(hex)\"><title>Steno</title>\(paths)</svg>"
                .write(to: out.appendingPathComponent(name + suffix + ".svg"), atomically: true, encoding: .utf8)
            for height in heights {
                let k = CGFloat(height) / size.height
                try bitmap(width: Int((size.width * k).rounded(.up)), height: height) { ctx in
                    ctx.translateBy(x: 0, y: CGFloat(height)); ctx.scaleBy(x: k, y: -k)
                    ctx.setFillColor(color.cgColor)
                    for part in parts {
                        ctx.saveGState()
                        ctx.translateBy(x: part.x, y: part.y); ctx.scaleBy(x: part.scale, y: part.scale)
                        ctx.addPath(part.outline.path); ctx.fillPath()
                        ctx.restoreGState()
                    }
                }.write(to: out.appendingPathComponent("\(name)\(suffix)-\(height).png"))
            }
        }
    }
}
