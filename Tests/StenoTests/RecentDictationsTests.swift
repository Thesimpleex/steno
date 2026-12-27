import AppKit
import XCTest
@testable import Steno

/// „Zuletzt diktiert“ in der Menüleiste und was die Aufbewahrung dafür bedeutet – mit eigener Datei, nie dem echten Verlauf.
final class RecentDictationsTests: XCTestCase {
    private var file: URL!
    private var savedDays = 7

    override func setUp() {
        savedDays = Settings.historyDays
        file = FileManager.default.temporaryDirectory.appendingPathComponent("steno-tests-\(UUID().uuidString).json")
    }

    override func tearDown() {
        Settings.historyDays = savedDays
        try? FileManager.default.removeItem(at: file)
    }

    // MARK: Verlauf

    func testTheNewestFiveComeFirst() {
        let store = HistoryStore(file: file, retentionDays: 7)
        for i in 1...7 { store.add("Diktat \(i)") }
        XCTAssertEqual(store.recent().map(\.text), ["Diktat 7", "Diktat 6", "Diktat 5", "Diktat 4", "Diktat 3"])
        store.flush()
    }

    func testNothingWithoutAHistory() {
        let store = HistoryStore(file: file, retentionDays: 0)
        store.add("Geheim")
        XCTAssertTrue(store.recent().isEmpty)
        store.flush()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testTurningTheHistoryOffEmptiesTheList() {
        let store = HistoryStore(file: file, retentionDays: 7)
        store.add("Vorher")
        store.retentionDays = 0
        XCTAssertTrue(store.recent().isEmpty)
        store.flush()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testAShorterRetentionDropsOlderDictations() throws {
        let entries = [HistoryEntry(date: .now.addingTimeInterval(-3_600), text: "Heute"),
                       HistoryEntry(date: .now.addingTimeInterval(-3 * 86_400), text: "Vor drei Tagen")]
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(entries).write(to: file)
        let store = HistoryStore(file: file, retentionDays: 7)
        XCTAssertEqual(store.recent().map(\.text), ["Heute", "Vor drei Tagen"])
        store.retentionDays = 1
        XCTAssertEqual(store.recent().map(\.text), ["Heute"])
        store.flush()
    }

    // MARK: Menü

    func testNoSectionWithoutDictations() {
        XCTAssertTrue(items([]).isEmpty)
    }

    /// Je Diktat zwei Einträge: macOS zeigt den zweiten anstelle des ersten, solange ⌥ gedrückt ist.
    func testEachDictationPastesAndCopiesWithOption() {
        let items = items(["Hallo\nWelt", "Zweites"])
        XCTAssertEqual(items.count, 5)
        XCTAssertTrue(items[0].isSectionHeader)
        XCTAssertEqual(items[1].title, "Hallo Welt")
        XCTAssertEqual(items[1].representedObject as? String, "Hallo\nWelt", "eingefügt wird der ganze Text")
        XCTAssertEqual(items[1].action, #selector(Receiver.insertText))
        XCTAssertFalse(items[1].isAlternate)
        XCTAssertEqual(items[1].keyEquivalentModifierMask, [])
        XCTAssertEqual(items[2].representedObject as? String, "Hallo\nWelt")
        XCTAssertEqual(items[2].action, #selector(Receiver.copyText))
        XCTAssertTrue(items[2].isAlternate)
        XCTAssertEqual(items[2].keyEquivalentModifierMask, .option)
        XCTAssertTrue(items.dropFirst().allSatisfy { $0.target === receiver && $0.isEnabled })
    }

    func testLongDictationsAreShortenedAtAWord() {
        XCTAssertEqual(RecentDictations.preview("Kurz"), "Kurz")
        XCTAssertEqual(RecentDictations.preview("Bitte die Präsentation bis Freitag schicken", limit: 25), "Bitte die Präsentation …")
        XCTAssertEqual(RecentDictations.preview("  viel \n\n Platz\t"), "viel Platz")
        XCTAssertEqual(RecentDictations.preview(String(repeating: "x", count: 60), limit: 10), "xxxxxxxxxx …")
    }

    // MARK: Hilfen

    private let receiver = Receiver()

    private func items(_ texts: [String]) -> [NSMenuItem] {
        RecentDictations.items(texts.map { HistoryEntry(date: .now, text: $0) }, target: receiver,
                               insert: #selector(Receiver.insertText), copy: #selector(Receiver.copyText))
    }

    private final class Receiver: NSObject {
        @objc func insertText() {}
        @objc func copyText() {}
    }
}
