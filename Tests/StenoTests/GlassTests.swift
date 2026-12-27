import SwiftUI
import XCTest
@testable import Steno

/// Durchscheinend nur, wenn weder die Einstellung noch die Bedienungshilfen dagegen sprechen.
@MainActor
final class GlassTests: XCTestCase {
    private func hasMaterial(_ view: some View) -> Bool {
        let host = NSHostingView(rootView: view.frame(width: 200, height: 100))
        host.frame = NSRect(x: 0, y: 0, width: 200, height: 100)
        host.layoutSubtreeIfNeeded()
        func search(_ view: NSView) -> Bool { view is NSVisualEffectView || view.subviews.contains(where: search) }
        return search(host)
    }

    private func withSetting(_ value: Bool, _ body: () -> Void) {
        let before = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        UserDefaults.standard.setVolatileDomain(before.merging([Settings.translucentKey: value]) { $1 }, forName: UserDefaults.argumentDomain)
        body()
        UserDefaults.standard.setVolatileDomain(before, forName: UserDefaults.argumentDomain)
    }

    func testSettingTurnsMaterialOff() {
        // Die Bedienungshilfen des Macs, auf dem der Test läuft, sollen hier nicht mitreden.
        let desk = Desk().environment(\._accessibilityReduceTransparency, false).environment(\._colorSchemeContrast, .standard)
        withSetting(true) { XCTAssertTrue(hasMaterial(desk)) }
        withSetting(false) { XCTAssertFalse(hasMaterial(desk)) }
    }

    func testAccessibilityTurnsMaterialOff() {
        withSetting(true) {
            XCTAssertFalse(hasMaterial(Desk().environment(\._accessibilityReduceTransparency, true)))
            XCTAssertFalse(hasMaterial(Desk().environment(\._colorSchemeContrast, .increased)))
        }
    }

    /// Neben der Tastenkappe steht der Name ohne Zeichen; „fn“ gehört dagegen zum Namen.
    func testPlainHotKeyName() {
        for key in HotKey.allCases where key != .function {
            XCTAssertFalse(key.plainName.contains(key.symbol))
            XCTAssertEqual(key.plainName, key.plainName.trimmingCharacters(in: .whitespaces))
        }
        XCTAssertEqual(HotKey.function.plainName, HotKey.function.name)
    }
}
