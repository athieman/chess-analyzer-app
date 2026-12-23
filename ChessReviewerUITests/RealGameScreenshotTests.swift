import XCTest

/// Captures the two store screenshots that need a REAL game: the review
/// screen with an honest eval bar, and the "find the better move" training
/// pause. The game (Nakamura--Carlsen, chess.com, Sept 2026, 115 moves,
/// 1-0) ships in the app bundle and the seed hook installs it beside the
/// demo library -- the synthetic games make nonsense evals, and screenshots
/// must not ship nonsense. This test only navigates: seed, widen the
/// training scope, open the game, capture as analysis progresses.
final class RealGameScreenshotTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
        // launch() merely foregrounds a running instance; terminate first
        // so the seed hook actually runs.
        app.terminate()
        app.launchArguments += ["-SEED_TEST_DATA", "1", "-SKIP_NETWORK_SYNC", "1"]
        app.launch()
    }

    override func tearDown() {
        app = nil
        super.tearDown()
    }

    private func capture(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let dest = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("appstore-\(name).png")
        try? shot.pngRepresentation.write(to: dest)
        print("SCREENSHOT_SAVED \(dest.path)")
    }

    /// The app can resume wherever a previous session left it (scene state
    /// restoration parks it on the account page), and the first frames
    /// after launch show nothing at all -- wait for ANY page to render,
    /// then walk back to the home screen where the toggles live.
    private func normalizeToHomeScreen() {
        let settled = app.buttons.matching(NSPredicate(
            format: "label CONTAINS[c] 'test user' OR label CONTAINS[c] 'check for new games'"))
            .firstMatch
        XCTAssertTrue(settled.waitForExistence(timeout: 30), "the app should render something")
        for _ in 0..<3 {
            let onAccountPage = app.buttons.matching(
                NSPredicate(format: "label CONTAINS[c] 'check for new games'")).firstMatch.exists
            guard onAccountPage else { break }
            let back = app.navigationBars.buttons.element(boundBy: 0)
            guard back.waitForExistence(timeout: 3) else { break }
            back.tap()
            Thread.sleep(forTimeInterval: 1)
        }
    }


    /// Capture tests run only when the operator drops the marker file —
    /// they are screenshot utilities, not correctness tests (the journeys
    /// already cover the same flows with the seeded library), and their
    /// scroll geometry is tuned for one simulator. Normal suite runs and
    /// CI skip them:
    ///
    ///   touch /tmp/chess-reviewer-screenshot-tests
    ///   xcodebuild test ... -only-testing:ChessReviewerUITests/RealGameScreenshotTests
    ///
    private func screenshotRunRequested() -> Bool {
        FileManager.default.fileExists(atPath: "/tmp/chess-reviewer-screenshot-tests")
    }

    func testReviewAndTrainingPause() throws {
        try XCTSkipIf(!screenshotRunRequested(),
                      "screenshot capture: touch /tmp/chess-reviewer-screenshot-tests to run")


        normalizeToHomeScreen()

        // Training scope: pause on either side's mistakes AND inaccuracies
        // (defaults cover only the profile player's; testuser plays neither
        // side). The settings rows sit below the fold in a lazy List.
        for label in ["Include Opponent's Moves", "Include Inaccuracies"] {
            var toggle = app.switches.matching(
                NSPredicate(format: "label CONTAINS[c] %@", label)).firstMatch
            var attempts = 0
            while !toggle.exists && attempts < 12 {
                app.swipeUp()
                attempts += 1
                toggle = app.switches.matching(
                    NSPredicate(format: "label CONTAINS[c] %@", label)).firstMatch
            }
            XCTAssertTrue(toggle.waitForExistence(timeout: 5), "switch \(label)")
            if toggle.value as? String != "1" { toggle.tap() }
            XCTAssertEqual(toggle.value as? String, "1", "toggle \(label) should be on")
            for _ in 0..<12 { app.swipeDown() }
        }

        // Open the seeded account.
        var account = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] 'Test User'")).firstMatch
        var attempts = 0
        while !account.exists && attempts < 12 {
            app.swipeDown()
            attempts += 1
            account = app.buttons.matching(
                NSPredicate(format: "label CONTAINS[c] 'Test User'")).firstMatch
        }
        XCTAssertTrue(account.waitForExistence(timeout: 10))
        account.tap()
        XCTAssertTrue(app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] 'check for new games'")).firstMatch
            .waitForExistence(timeout: 15))

        // The injected game: newest month, so the row should be realized.
        let gameRow = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] 'Nakamura'")).firstMatch
        if !gameRow.waitForExistence(timeout: 3) {
            let month = app.buttons.matching(
                NSPredicate(format: "label CONTAINS[c] '2026'")).firstMatch
            XCTAssertTrue(month.waitForExistence(timeout: 10), "a 2026 month group should exist")
            month.tap()
        }
        XCTAssertTrue(gameRow.waitForExistence(timeout: 10), "the Nakamura game row should appear")
        gameRow.tap()

        // The review opens and analysis starts on its own.
        XCTAssertTrue(app.descendants(matching: .any)["square-e1"]
            .waitForExistence(timeout: 15), "the review board should appear")
        // "Start of game" labels the DISPLAYED position, which stays at
        // ply 0 while analysis runs in the background — step the board
        // forward with the transport controls instead, and let the
        // progressive analysis catch up before capturing.
        let next = app.buttons["transport-next"]
        XCTAssertTrue(next.waitForExistence(timeout: 10), "transport controls should exist")
        for _ in 0..<16 {
            next.tap()
            Thread.sleep(forTimeInterval: 0.4)
        }
        Thread.sleep(forTimeInterval: 25)
        capture("real-01-review")

        // The training pause fires during AUTO-PLAY (maybeStartTraining is
        // called only as playback advances), so rewind to move one — an
        // inaccuracy before the captured ply would otherwise be skipped —
        // and press play. Playback halts on the first triggering move.
        let first = app.buttons["transport-first"]
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        first.tap()
        let play = app.buttons["transport-play"]
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        play.tap()

        let pause = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS[c] 'try to find a better move'")).firstMatch
        XCTAssertTrue(pause.waitForExistence(timeout: 600),
                      "the training pause should fire on a bad move")
        capture("real-02-pause")
    }
}
