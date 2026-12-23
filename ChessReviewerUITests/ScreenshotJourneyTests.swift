import XCTest

/// App Store screenshot capture. Not a correctness test — it navigates the
/// seeded library the same way the journeys do and saves a full-resolution
/// PNG of each headline screen to the simulator's tmp directory (copied to
/// the host afterwards). Scoped to explicit runs; the suite never picks it
/// up by accident... well, it does list it, but its assertions are just the
/// journeys' own, so a failure here means a real UI regression:
///
///   xcodebuild test ... -only-testing:ChessReviewerUITests/ScreenshotJourneyTests
final class ScreenshotJourneyTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += ["-SEED_TEST_DATA", "1", "-SKIP_NETWORK_SYNC", "1"]
        app.launch()
    }

    override func tearDown() {
        app = nil
        super.tearDown()
    }

    /// Save a full-resolution screenshot; the host reads these out of the
    /// test runner container's tmp directory afterwards.
    private func capture(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let dest = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("appstore-\(name).png")
        try? shot.pngRepresentation.write(to: dest)
        print("SCREENSHOT_SAVED \(dest.path)")
    }

    private func openAccount() {
        let account = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] 'Test User'")).firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 15))
        account.tap()
        let accountPage = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] 'check for new games'")).firstMatch
        XCTAssertTrue(accountPage.waitForExistence(timeout: 15))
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

    func testCaptureScreens() throws {
        try XCTSkipIf(!screenshotRunRequested(),
                      "screenshot capture: touch /tmp/chess-reviewer-screenshot-tests to run")


        // 1. Home: the account row plus the app's one-tap setup framing.
        let account = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] 'Test User'")).firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 15))
        capture("01-home")

        // 2. The account's games, newest first.
        openAccount()
        capture("02-games")

        // 3. The flagship: a reviewed game with live analysis — board,
        //    classification colors, eval bar. Analysis starts on its own.
        let gameRow = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] 'testuser'")).firstMatch
        if !gameRow.waitForExistence(timeout: 3) {
            let month = app.buttons.matching(
                NSPredicate(format: "label CONTAINS[c] '2024'")).firstMatch
            XCTAssertTrue(month.waitForExistence(timeout: 10))
            month.tap()
        }
        XCTAssertTrue(gameRow.waitForExistence(timeout: 10))
        gameRow.tap()
        let board = app.descendants(matching: .any)["square-e1"]
        XCTAssertTrue(board.waitForExistence(timeout: 15))
        let legend = app.staticTexts["Brilliant"]
        let analyzing = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH[c] 'Analyzing'")).firstMatch
        if !analyzing.waitForExistence(timeout: 5) {
            XCTAssertTrue(legend.waitForExistence(timeout: 30))
        }
        // Let a few more moves evaluate so the eval bar has a story.
        Thread.sleep(forTimeInterval: 3)
        capture("03-review")

        // 4. Puzzles: the bank built from the player's own games. Leave
        //    the review via the navigation bar's back button, then the
        //    account page's Puzzles tab.
        let back = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(back.waitForExistence(timeout: 10))
        back.tap()
        let puzzles = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] 'puzzles'")).firstMatch
        XCTAssertTrue(puzzles.waitForExistence(timeout: 10))
        puzzles.tap()
        Thread.sleep(forTimeInterval: 2)
        capture("04-puzzles")
    }
}