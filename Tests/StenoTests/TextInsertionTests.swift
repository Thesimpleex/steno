import AppKit
import XCTest
@testable import Steno

final class TextInsertionTests: XCTestCase {
    /// Die Antworten kommen in der Reihenfolge der Fragen – so landen Diktate in ihrer Reihenfolge.
    func testAnswersKeepTheirOrder() {
        var order: [Int] = []
        let done = expectation(description: "alle Antworten")
        for i in 0..<20 {
            TextInsertion.inspect(probe: false) { target in
                XCTAssertFalse(target.canType, "ohne Nachfrage wird nichts eingefügt")
                order.append(i)
                if i == 19 { done.fulfill() }
            }
        }
        wait(for: [done], timeout: 2)
        XCTAssertEqual(order, Array(0..<20))
    }

    /// Bei gesperrtem Mac geht nichts an die Tastatur – auch nicht, was vor dem Sperren schon auf dem Weg war.
    func testNothingIsTypedWhilePaused() {
        TextInsertion.isPaused = true
        defer { TextInsertion.isPaused = false }
        XCTAssertFalse(TextInsertion.mayType, "gilt beim Nachsehen, vor ⌘V und vor Return")
        let done = expectation(description: "Antwort")
        TextInsertion.inspect { target in
            XCTAssertFalse(target.canType)
            XCTAssertNil(target.app)
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
    }

    /// Zwischen Nachsehen und Einfügen kann eine andere App nach vorn kommen – dann geht nichts dorthin.
    func testPastesOnlyWhereItLooked() throws {
        let (looked, other) = try twoOtherApps()
        let target = TextInsertion.Target(canType: true, app: looked)
        XCTAssertTrue(target.isCurrent(frontmost: looked, ownField: false))
        XCTAssertFalse(target.isCurrent(frontmost: other, ownField: false))
        XCTAssertFalse(target.isCurrent(frontmost: looked, ownField: true), "inzwischen hat das Notizfeld die Tastatur")
        XCTAssertFalse(TextInsertion.Target().isCurrent(frontmost: looked, ownField: false), "nichts gefunden")
    }

    /// Das Notizfeld hat die Tastatur, auch wenn macOS Steno nicht nach vorn gelassen hat.
    func testOwnFieldCountsWithoutStenoInFront() throws {
        let (front, _) = try twoOtherApps()
        let target = TextInsertion.Target(canType: true, characterBefore: "", app: .current)
        XCTAssertTrue(target.isCurrent(frontmost: front, ownField: true))
        XCTAssertFalse(target.isCurrent(frontmost: .current, ownField: false), "das Feld ist schon zu")
    }

    /// Return geht nur an die App, in der es gedrückt wurde – nicht an eine, zu der man inzwischen gewechselt hat.
    func testSendsOnlyToTheAppWhereReturnWasPressed() throws {
        let (slack, terminal) = try twoOtherApps()
        let receiver = TextInsertion.Receiver(slack)
        XCTAssertTrue(TextInsertion.Target(canType: true, app: slack).belongs(to: receiver))
        XCTAssertFalse(TextInsertion.Target(canType: true, app: terminal).belongs(to: receiver))
        XCTAssertFalse(TextInsertion.Target().belongs(to: receiver), "nichts gefunden")
        XCTAssertFalse(TextInsertion.Target(canType: true, app: .current).belongs(to: receiver), "jetzt im Notizfeld")
        XCTAssertTrue(TextInsertion.Target(canType: true, app: .current).belongs(to: TextInsertion.Receiver(.current)))
    }

    private func twoOtherApps() throws -> (NSRunningApplication, NSRunningApplication) {
        let apps = NSWorkspace.shared.runningApplications.filter { $0 != .current }
        guard apps.count >= 2 else { throw XCTSkip("braucht zwei laufende Apps") }
        return (apps[0], apps[1])
    }
}

final class ScreenLockTests: XCTestCase {
    func testReadsTheSession() {
        let open: [String: Any] = [kCGSessionOnConsoleKey as String: true]
        let locked: [String: Any] = [kCGSessionOnConsoleKey as String: true, "CGSSessionScreenIsLocked": true]
        let behind: [String: Any] = [kCGSessionOnConsoleKey as String: false]
        XCTAssertFalse(ScreenLock.isLocked(open))
        XCTAssertFalse(ScreenLock.isAway(open))
        XCTAssertTrue(ScreenLock.isLocked(locked))
        XCTAssertTrue(ScreenLock.isAway(locked))
        XCTAssertTrue(ScreenLock.isAway(behind), "ein anderer Benutzer ist vorn")
        XCTAssertFalse(ScreenLock.isLocked(behind), "das allein verbietet das Einfügen nicht")
        XCTAssertFalse(ScreenLock.isAway(nil), "ohne Auskunft gilt der Mac als offen")
    }
}
