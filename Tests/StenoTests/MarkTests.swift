import XCTest
@testable import Steno

final class MarkTests: XCTestCase {
    /// Größe und Pfad gehören zusammen: Sonst sitzt das Zeichen in Menüleiste, Fenster und App-Symbol schief.
    func testOutlinesFillTheirBox() {
        for (name, outline) in [("ink", Mark.ink), ("small", Mark.small), ("word", Mark.word)] {
            let box = outline.path.boundingBoxOfPath
            XCTAssertEqual(box.minX, 0, accuracy: 0.6, name)
            XCTAssertEqual(box.minY, 0, accuracy: 0.6, name)
            XCTAssertEqual(box.width, outline.size.width, accuracy: 0.8, name)
            XCTAssertEqual(box.height, outline.size.height, accuracy: 0.8, name)
        }
    }

    /// Die Teilstücke ergeben zusammen das ganze Zeichen, und die Feder überstreicht jedes davon vollständig.
    func testPiecesCoverTheMark() {
        for (mark, pieces) in [(Mark.ink.path, Mark.pieces), (Mark.small.path, Mark.smallPieces)] {
            let whole = pieces[0].ink.path.union(pieces[1].ink.path)
            let tolerance = area(mark) * 0.01  // die Naht ist rund, die Kurven sind etwas anders unterteilt
            XCTAssertLessThan(area(mark.subtracting(whole)), tolerance)
            XCTAssertLessThan(area(whole.subtracting(mark)), tolerance)
            for piece in pieces {
                let written = piece.stroke.path.copy(strokingWithWidth: piece.strokeWidth, lineCap: .round, lineJoin: .round, miterLimit: 1)
                XCTAssertLessThan(area(piece.ink.path.subtracting(written)), 1)
            }
            XCTAssertEqual(pieces[0].range.upperBound, pieces[1].range.lowerBound)
        }
    }

    /// Fläche, auf einem Raster von 0,5 ausgezählt.
    private func area(_ path: CGPath) -> CGFloat {
        guard !path.isEmpty else { return 0 }
        var hits = 0
        for x in stride(from: 0.1, to: 100, by: 0.5) { for y in stride(from: 0.1, to: 84, by: 0.5) where path.contains(CGPoint(x: x, y: y)) { hits += 1 } }
        return CGFloat(hits) * 0.25
    }

    func testMenuBarImageIsTemplate() {
        XCTAssertTrue(Glyph.idle.isTemplate && Glyph.recording.isTemplate)
        XCTAssertNotEqual(Glyph.idle.tiffRepresentation, Glyph.recording.tiffRepresentation)
    }
}
