import AppKit
import SwiftUI

/// Der Live-Text als eine einzige laufende Zeile. Jedes Wort hat seinen festen Platz darauf, bewegt wird nur das Ganze:
/// Läuft die Zeile voll, gleitet sie nach links, und die letzten Worte bleiben zu sehen.
struct LiveTextLayout: Equatable {
    struct Word: Equatable, Identifiable {
        let id: Int  // Stelle im Text
        var text: String
        var confirmed: Bool
    }

    struct Place: Equatable, Identifiable {
        let id: Int  // bleibt dem Wort auch dann, wenn davor welche dazukommen oder wegfallen
        let word: Word
        let x: CGFloat, width: CGFloat
    }

    static let lineHeight: CGFloat = 24
    static let font: NSFont = {
        let system = NSFont.systemFont(ofSize: 16.5)
        return system.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: 16.5) } ?? system
    }()

    private(set) var places: [Place] = []
    /// So breit ist das Fenster auf die Zeile, und so weit ist sie schon hinausgelaufen.
    private(set) var width: CGFloat = 0
    private(set) var scroll: CGFloat = 0

    init() {}

    /// `previous`: Was dort zu sehen war, bleibt an seinem Platz – auch wenn Whisper davor, längst außer Sicht, noch
    /// Wörter berichtigt, einfügt oder streicht.
    init(_ words: [Word], after previous: Self = Self(), width: CGFloat, measure: (String) -> CGFloat = Self.measured) {
        self.width = width
        guard !words.isEmpty else { return }
        let space = measure(" "), sizes = words.map { measure($0.text) }
        let seen = previous.places.drop { $0.x + $0.width <= previous.scroll }
        let moved = Self.shift(of: seen.map(\.word), in: words)
        // Woran sich die Zeile festhält: am ersten sichtbaren Wort, das noch dasteht. Solange nichts hinausgelaufen ist,
        // am Anfang; sonst verschwände ein vorn eingefügtes Wort.
        let still = seen.first { words.indices.contains($0.word.id + moved) && Self.same($0.word, words[$0.word.id + moved]) }
        let held = previous.runs ? still ?? seen.first : nil
        var x = previous.start
        if let held, words.indices.contains(held.word.id + moved) {
            x = held.x - sizes[..<(held.word.id + moved)].reduce(0) { $0 + $1 + space }
        }
        let first = (previous.places.first?.id ?? 0) - moved
        places = zip(words, sizes).map { word, size in
            defer { x += size + space }
            return Place(id: first + word.id, word: word, x: x, width: size)
        }
        let needed = max(start, end - width)
        // Etwas kürzer geworden: stehen bleiben, sonst liefe die Zeile zurück und gleich wieder vor.
        let keeps = previous.width == width && previous.scroll > needed && previous.scroll - needed < width / 2
        scroll = keeps ? previous.scroll : needed
    }

    private var start: CGFloat { places.first?.x ?? 0 }
    private var end: CGFloat { places.last.map { $0.x + $0.width } ?? 0 }
    /// Links ist schon etwas hinausgelaufen.
    var runs: Bool { scroll > start + 0.5 }
    /// Was zu sehen ist, dazu eine Breite davor: Beim Gleiten ist es noch unterwegs.
    var nearby: ArraySlice<Place> { places[(places.firstIndex { $0.x + $0.width > scroll - width } ?? places.endIndex)...] }

    /// Um so viele Stellen sind `seen` im neuen Text verrutscht, weil davor Wörter dazukamen oder wegfielen.
    static func shift(of seen: [Word], in words: [Word]) -> Int {
        func hits(_ shift: Int) -> Int { seen.count { words.indices.contains($0.id + shift) && same($0, words[$0.id + shift]) } }
        let there = seen.count { $0.id < words.count }
        var best = (shift: 0, hits: hits(0))
        if there > 0, best.hits == there { return 0 }
        for distance in 1...24 {
            for shift in [-distance, distance] {
                let found = hits(shift)
                // Ein einzelnes „und“ beweist noch nichts, und in einer Aufzählung gleicht ein Satz dem vorigen: Weiter weg
                // muss fast alles stimmen.
                if found > best.hits, found >= min(2, seen.count), distance <= 3 || found >= seen.count - 1 { best = (shift, found) }
            }
        }
        return best.shift
    }

    /// Dasselbe Wort, auch wenn sich Satzzeichen oder Großschreibung geändert haben.
    private static func same(_ one: Word, _ other: Word) -> Bool {
        func plain(_ word: Word) -> String { word.text.lowercased().filter { $0.isLetter || $0.isNumber } }
        return one.text == other.text || plain(one) == plain(other)
    }

    static func measured(_ text: String) -> CGFloat {
        if let known = widths[text] { return known }
        let width = (text as NSString).size(withAttributes: [.font: font]).width
        if widths.count > 4_000 { widths.removeAll() }
        widths[text] = width
        return width
    }

    private static var widths: [String: CGFloat] = [:]  // nur auf dem Hauptthread

    static func forgetWidths() { widths.removeAll() }

    /// Gesicherter und vorläufiger Text als Folge von Wörtern. Satzzeichen am Anfang des vorläufigen Teils gehören zum
    /// Wort davor.
    static func words(of text: LiveText) -> [Word] {
        var words = text.confirmed.split(whereSeparator: \.isWhitespace).map(String.init).enumerated()
            .map { Word(id: $0.offset, text: $0.element, confirmed: true) }
        var rest = text.tentative.split(whereSeparator: \.isWhitespace).map(String.init)
        if let first = rest.first, !words.isEmpty, first.allSatisfy(\.isPunctuation), first != "–", first != "-" {
            words[words.count - 1].text += first
            rest.removeFirst()
        }
        for word in rest { words.append(Word(id: words.count, text: word, confirmed: false)) }
        return words
    }
}

/// Lässt den Text wachsen statt aufblitzen: Whisper liefert alle paar Augenblicke mehrere Wörter auf einmal, sichtbar
/// werden sie nacheinander. Was schon dasteht, wird an Ort und Stelle berichtigt und verschwindet nicht wieder.
struct LiveTextFlow {
    private(set) var target: [LiveTextLayout.Word] = []
    /// So viele Wörter waren schon zu sehen. Zieht Whisper welche kurz zurück, laufen sie danach nicht noch einmal ein.
    private(set) var shown = 0

    var visible: [LiveTextLayout.Word] { Array(target.prefix(shown)) }
    var isBehind: Bool { shown < target.count }

    mutating func aim(at text: LiveText) {
        let next = LiveTextLayout.words(of: text)
        // Kam weiter vorn ein Wort dazu, bleibt das letzte sichtbare trotzdem stehen.
        shown = max(0, shown + LiveTextLayout.shift(of: visible.suffix(8), in: next))
        target = next
    }

    /// Ein Schritt; ein großer Rückstand wird schneller aufgeholt, damit die Anzeige nie hinterherhinkt.
    mutating func step() { if isBehind { shown = min(target.count, shown + max(1, (target.count - shown) / 6)) } }
    mutating func finish() { shown = max(shown, target.count) }
}

/// Die laufende Zeile. Gesichertes in voller Farbe, Vorläufiges gedämpft.
struct LiveTextView: View {
    private static let entry: CGFloat = 9

    let layout: LiveTextLayout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .leading) {
            ForEach(layout.nearby) { place in
                Text(place.word.text)
                    .foregroundStyle(place.word.confirmed ? Theme.onGlass : Theme.onGlassQuiet)
                    .fixedSize()
                    .offset(x: place.x)
                    .transition(.asymmetric(insertion: .opacity.animation(reduceMotion ? nil : .easeOut(duration: 0.2)), removal: .identity))
            }
        }
        .font(Font(LiveTextLayout.font))
        .transaction { $0.animation = nil }  // Berichtigte Wörter rücken sofort an ihren Platz …
        .geometryGroup()  // … die Zeile als Ganzes aber gleitet
        .offset(x: -layout.scroll)
        .geometryGroup()  // wandert mit der wachsenden Fläche, statt vorauszuspringen
        .frame(width: layout.width + Self.entry, height: LiveTextLayout.lineHeight, alignment: .leading)
        // Links läuft der Text weich hinaus, rechts gleitet er weich herein.
        .mask {
            HStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(layout.runs ? 0 : 1), .black], startPoint: .leading, endPoint: .trailing).frame(width: 32)
                Rectangle()
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: Self.entry)
            }
        }
        .padding(.trailing, -Self.entry)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(layout.places.map(\.word.text).joined(separator: " "))
    }
}
