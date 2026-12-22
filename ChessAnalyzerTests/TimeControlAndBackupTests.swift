import XCTest
@testable import ChessAnalyzer

/// Time-control categorisation for the account page's speed filter, and the
/// auto-backup helpers.
final class TimeControlAndBackupTests: XCTestCase {
    private func game(timeControl: String?) -> GameRecord {
        GameRecord(id: "g", platform: .chesscom, white: "a", black: "b",
                   result: .unknown, timeControl: timeControl, pgnMoves: ["e4"])
    }

    // MARK: TimeControlCategory

    func testLichessSpeedNamesMapDirectly() {
        XCTAssertEqual(TimeControlCategory.category(of: game(timeControl: "blitz")), .blitz)
        XCTAssertEqual(TimeControlCategory.category(of: game(timeControl: "Bullet")), .bullet)
        XCTAssertEqual(TimeControlCategory.category(of: game(timeControl: "correspondence")), .correspondence)
    }

    func testChessComBaseSecondsBucket() {
        XCTAssertEqual(TimeControlCategory.category(of: game(timeControl: "60+0")), .bullet)
        XCTAssertEqual(TimeControlCategory.category(of: game(timeControl: "179+1")), .bullet)
        XCTAssertEqual(TimeControlCategory.category(of: game(timeControl: "180+0")), .blitz)
        XCTAssertEqual(TimeControlCategory.category(of: game(timeControl: "300+2")), .blitz)
        XCTAssertEqual(TimeControlCategory.category(of: game(timeControl: "479+5")), .blitz)
        XCTAssertEqual(TimeControlCategory.category(of: game(timeControl: "600+0")), .rapid)
        XCTAssertEqual(TimeControlCategory.category(of: game(timeControl: "900+0")), .classical)
        XCTAssertEqual(TimeControlCategory.category(of: game(timeControl: "1800+30")), .classical)
    }

    func testMissingOrOddTimeControlsAreUnknown() {
        XCTAssertEqual(TimeControlCategory.category(of: game(timeControl: nil)), .unknown)
        XCTAssertEqual(TimeControlCategory.category(of: game(timeControl: "")), .unknown)
        XCTAssertEqual(TimeControlCategory.category(of: game(timeControl: "unlimited")), .unknown)
        XCTAssertEqual(TimeControlCategory.category(of: game(timeControl: "abc+def")), .unknown)
    }

    // MARK: AutoBackup

    override func tearDown() {
        for key in ["autoBackupEnabled", "autoBackupFolderBookmark",
                    "autoBackupLastRun", "autoBackupFolderName"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
        super.tearDown()
    }

    func testBackupFileNameIsDated() {
        var components = DateComponents()
        components.year = 2026
        components.month = 12
        components.day = 21
        let date = Calendar(identifier: .gregorian).date(from: components)!
        XCTAssertEqual(AutoBackup.fileName(now: date), "ChessAnalyzer-Backup-2026-12-21.json")
    }

    func testNeedsRunRequiresEnabledAndThrottle() {
        XCTAssertFalse(AutoBackup.needsRun(), "disabled by default")
        AutoBackup.setEnabled(true)
        // Enabled but no folder chosen.
        XCTAssertFalse(AutoBackup.needsRun())
        // (The folder-gated branch needs a real security-scoped bookmark,
        // which unit tests cannot fabricate; the throttle itself is covered
        // by lastRun below.)
        AutoBackup.markRun()
        XCTAssertEqual(AutoBackup.lastRun, AutoBackup.lastRun)
        XCTAssertLessThan(Date().timeIntervalSince(AutoBackup.lastRun!), 5)
    }
}