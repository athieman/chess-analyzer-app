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
        app.launchEnvironment["SEED_TEST_DATA"] = "1"
        app.launchEnvironment["SKIP_NETWORK_SYNC"] = "1"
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

        // Training scope comes from the seed hook (see Store.seedUITestDataIfNeeded):
        // pause on either side's mistakes and blunders, inaccuracies off.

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

        // The bundled game, identified by its unique rating pair — both
        // Hikaru and Magnus appear in every Carlsen/Nakamura row, so the
        // name alone is ambiguous. If this is missing, the seed hook did
        // not run (env vars lost?) and every later capture would be of
        // the wrong game — fail here, in seconds, not after 16 minutes.
        // Rating format differs between screens ("3,361" vs "3361"), and
        // the month group may start collapsed — expand it like the
        // journeys do when the row is not realized.
        let gameRow = app.buttons.matching(NSPredicate(
            format: "label CONTAINS[c] '3,330' OR label CONTAINS[c] '3330'")).firstMatch
        if !gameRow.waitForExistence(timeout: 3) {
            let month = app.buttons.matching(
                NSPredicate(format: "label CONTAINS[c] '2025'")).firstMatch
            XCTAssertTrue(month.waitForExistence(timeout: 10),
                          "a 2025 month group should exist for the bundled game")
            month.tap()
        }
        var rowAttempts = 0
        while !gameRow.exists && rowAttempts < 10 {
            app.swipeUp()
            rowAttempts += 1
        }
        XCTAssertTrue(gameRow.waitForExistence(timeout: 10),
                      "the bundled game (Carlsen 3330) should be in the seeded library — "
                      + "if this fails, the seed hook did not run")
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

        // The first pause is whichever bad move comes first — usually a
        // mistake. The store shot wants the BLUNDER: skip each pause (Skip
        // resumes playback) until the panel's verdict says blunder.
        let pause = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS[c] 'try to find a better move'")).firstMatch
        XCTAssertTrue(pause.waitForExistence(timeout: 900),
                      "the training pause should fire on a mistake or blunder")
        // The verdict text names whoever played the move — "You just
        // played", "Your opponent just played", or (when the profile player
        // is in neither seat) the mover's name — so match the question's
        // tail, which every variant shares.
        let verdict = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS[c] 'just played' AND label CONTAINS[c] 'best move'")).firstMatch
        var onBlunder = verdict.exists
            && (verdict.label as String).lowercased().contains("blunder")
        for _ in 0..<10 where !onBlunder {
            let skip = app.buttons.matching(
                NSPredicate(format: "label == 'Skip'")).firstMatch
            XCTAssertTrue(skip.waitForExistence(timeout: 5), "Skip should be offered")
            skip.tap()
            XCTAssertTrue(pause.waitForExistence(timeout: 600),
                          "playback should pause on the next bad move")
            onBlunder = verdict.exists
                && (verdict.label as String).lowercased().contains("blunder")
        }
        XCTAssertTrue(onBlunder, "no blunder pause found in the bundled game")
        capture("real-02-pause")
    }
}
