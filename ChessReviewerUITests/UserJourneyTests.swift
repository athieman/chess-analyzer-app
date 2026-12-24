import XCTest

/// User-journey tests: the real app launches on the simulator and gets
/// tapped the way a person would — home screen, account page, the bottom
/// tabs, a game review with its analysis, a full move against Stockfish,
/// a Repertoire drill-down, a solved puzzle, a drag-and-drop move, a
/// training pause with the game-end dialog, and a promotion pick.
///
/// The tests are self-contained: SEED_TEST_DATA makes the app reset and
/// seed its own store (one account, two short legal games) on every
/// launch, and SKIP_NETWORK_SYNC keeps it off the chess.com/Lichess APIs.
/// Designed for the test simulator only — never the one holding the real
/// library.
final class UserJourneyTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
        // SKIP_NETWORK_SYNC: never touch the chess.com/Lichess APIs — the
        // seeded account is not a real one. SEED_TEST_DATA: the app resets
        // and seeds its own store on every launch (which container the
        // test runner's app uses can shift between xcodebuild runs, so an
        // external seeding script cannot target it reliably).
        app.launchEnvironment = ["SKIP_NETWORK_SYNC": "1", "SEED_TEST_DATA": "1"]
        app.launch()
    }

    override func tearDown() {
        app = nil
        super.tearDown()
    }

    // MARK: Helpers

    /// Wait for the home screen and open the seeded account. The row's
    /// label combines the name with its subtitle texts, so match on
    /// containment rather than an exact string.
    private func openAccount() {
        let account = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] 'Test User'")).firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 15), "the seeded account row should appear on the home screen")
        account.tap()
        // The account page's proof-of-load is its "Check for New Games"
        // button (matched case-insensitively; exact-label queries have
        // gone stale against UI copy changes before).
        let accountPage = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] 'check for new games'")).firstMatch
        XCTAssertTrue(accountPage.waitForExistence(timeout: 15),
                      "the account page should load")
    }

    private func tapTab(_ label: String) {
        let tab = app.buttons[label]
        XCTAssertTrue(tab.waitForExistence(timeout: 10), "bottom tab '\(label)' should exist")
        tab.tap()
    }

    /// Debug aid: write the accessibility tree to the simulator's tmp dir
    /// (readable from the host) so failures can be diagnosed from the file.
    private func dumpTree(_ name: String) {
        let path = NSTemporaryDirectory() + "uitest-dump-\(name).txt"
        try? app.debugDescription.write(toFile: path, atomically: true, encoding: .utf8)
    }

    /// SwiftUI transforms some labels (List uppercases section headers),
    /// so text queries match case-insensitively on containment.
    private func text(_ fragment: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] '\(fragment)'")).firstMatch
    }

    /// Tap a board square. A plain `descendants["square-x"]` subscript can
    /// match several elements (the sheet-pushed puzzle view leaves the board
    /// in the hierarchy more than once), so prefer a hittable match.
    private func tapSquare(_ id: String) {
        let squares = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@", id))
        XCTAssertTrue(squares.firstMatch.waitForExistence(timeout: 5), "square \(id) should exist")
        var index = 0
        while index < squares.count {
            let square = squares.element(boundBy: index)
            if square.isHittable {
                square.tap()
                return
            }
            index += 1
        }
        squares.firstMatch.tap()
    }

    /// Whether a button exists, scrolling the list until it realizes
    /// (List cells below the fold are not in the hierarchy yet). Generous
    /// attempt count: a loaded simulator realizes cells slowly.
    private func buttonReaching(_ label: String) -> XCUIElement {
        let button = app.buttons[label]
        if button.waitForExistence(timeout: 5) { return button }
        var attempts = 0
        while attempts < 10 {
            app.swipeUp()
            attempts += 1
            if button.waitForExistence(timeout: 2) { return button }
        }
        return button
    }

    /// Tap a button that may sit below the fold: scroll until it exists
    /// and is hittable, then tap. (tap() does not scroll, and List cells
    /// only realize when visible — an existence check before scrolling
    /// would fail on exactly the buttons that need the scroll.)
    private func tapButtonReachingIt(_ label: String) {
        let button = buttonReaching(label)
        XCTAssertTrue(button.exists, "'\(label)' should exist")
        var attempts = 0
        while !button.isHittable && attempts < 3 {
            app.swipeUp()
            attempts += 1
        }
        XCTAssertTrue(button.isHittable, "'\(label)' should be reachable")
        button.tap()
    }

    // MARK: Journeys

    /// With no accounts, the add-account form IS the home page. A truly
    /// fresh container can't be simulated on a reused simulator (the
    /// container persists across runs), so this drives the real user path
    /// to the same state: delete the only account, and the add form must
    /// take over the screen — which is also what a first launch shows.
    func testNoAccountsShowsAddAccountForm() {
        let account = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] 'Test User'")).firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 15))
        account.press(forDuration: 0.6)
        let deleteItem = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] 'Delete Account'")).firstMatch
        XCTAssertTrue(deleteItem.waitForExistence(timeout: 5),
                      "the row's context menu should offer Delete Account")
        deleteItem.tap()
        let confirm = app.buttons.matching(
            NSPredicate(format: "label == 'Delete'")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "confirmation dialog")
        confirm.tap()

        let addTitle = app.staticTexts.matching(
            NSPredicate(format: "label == 'Add Account'")).firstMatch
        XCTAssertTrue(addTitle.waitForExistence(timeout: 10),
                      "with no accounts left, the add-account form should be the home page")
    }

    func testHomeScreen() {
        XCTAssertTrue(app.staticTexts["Chess Reviewer"].waitForExistence(timeout: 15))
        // The account row arrives with the async profile load — wait for
        // it rather than checking instantly. The backup and play rows sit
        // below the fold and only realize when scrolled to.
        let account = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] 'Test User'")).firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 15), "the seeded account should load")
        XCTAssertTrue(buttonReaching("Play vs Stockfish").exists)
        XCTAssertTrue(buttonReaching("Export Backup").exists)
        XCTAssertTrue(buttonReaching("Import Backup…").exists)
    }

    func testAccountPageAndBottomTabs() {
        openAccount()

        // All four bottom tabs are present, in order.
        for label in ["Analyze All", "Puzzles", "Repertoire", "Stats"] {
            XCTAssertTrue(app.buttons[label].exists, "tab '\(label)'")
        }

        // Stats tab shows the record section; tapping the active tab again
        // returns to the game list.
        tapTab("Stats")
        XCTAssertTrue(text("Record").waitForExistence(timeout: 10))
        tapTab("Stats")
        XCTAssertTrue(text("check for new games").waitForExistence(timeout: 10))

        // Repertoire classifies from the player's perspective: the
        // scholar's-mate game (1.e4 e5 2.Bc4, player is White) files under
        // the most specific match, Bishop's Opening; the e4/d5 game (player
        // is Black) files under its named family, "All Scandinavian
        // Defense" (the repertoire used to file it under the raw "1...d5").
        tapTab("Repertoire")
        if !text("Bishop").waitForExistence(timeout: 10) {
            dumpTree("repertoire")
            XCTFail("the scholar's-mate game should group under Bishop's Opening")
        }
        if !text("Scandinavian").waitForExistence(timeout: 5) {
            dumpTree("repertoire")
            XCTFail("the Black game should file under the Scandinavian Defense family")
        }
        tapTab("Repertoire")

        // Puzzles tab opens its screen.
        tapTab("Puzzles")
        XCTAssertTrue(app.staticTexts["Puzzles"].waitForExistence(timeout: 10))
    }

    func testAnalyzeAllStartAndCancel() {
        openAccount()
        tapTab("Analyze All")

        // The page offers the speed picker and a start button once the
        // estimate finishes counting. Buttons are matched case-insensitively:
        // exact-label queries have gone stale against UI copy changes before.
        XCTAssertTrue(text("Speed per Position").waitForExistence(timeout: 10))
        let start = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] 'start analyzing all games'")).firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 15))
        start.tap()

        // Progress appears with a cancel button; cancelling returns to start.
        let cancel = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] 'cancel analysis'")).firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 15), "the queue should start and show progress")
        cancel.tap()
        XCTAssertTrue(start.waitForExistence(timeout: 15), "cancelling should return to the start button")
    }

    func testGameReviewOpensAndAnalyzes() {
        openAccount()

        // A single month auto-expands, so the rows may already be visible;
        // tapping the header then would COLLAPSE it. Only tap when the
        // rows are not showing.
        let gameRow = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] 'testuser'")).firstMatch
        if !gameRow.waitForExistence(timeout: 3) {
            let month = app.buttons.matching(
                NSPredicate(format: "label CONTAINS[c] '2024'")).firstMatch
            XCTAssertTrue(month.waitForExistence(timeout: 10), "a month group should exist")
            month.tap()
        }
        if !gameRow.waitForExistence(timeout: 10) {
            dumpTree("no-gamerow")
            XCTFail("a game row should appear")
        }
        gameRow.tap()

        // The review shows the board and its analysis starts on its own.
        // The "Analyzing" label only shows until the first move is
        // evaluated (after that the live record takes over the status
        // bar), so the durable proof of analysis output is the
        // classification legend, which appears as soon as the first moves
        // land and stays.
        let board = app.descendants(matching: .any)["square-e1"]
        XCTAssertTrue(board.waitForExistence(timeout: 15), "the review board should appear")
        let analyzing = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH[c] 'Analyzing'")).firstMatch
        let legend = app.staticTexts["Brilliant"]
        if !analyzing.waitForExistence(timeout: 5) {
            XCTAssertTrue(
                legend.waitForExistence(timeout: 30),
                "analysis should start automatically when the review opens")
        }
    }

    /// A book move shows the book icon badge on the corner of the square
    /// its piece landed on. The played game's first move is 1.e4, which the
    /// engine's own tests guarantee is in the opening book, so after
    /// stepping to ply 1 the e4 square must carry the "book" badge.
    func testBookBadgeOnBookMoveDestinationSquare() {
        tapButtonReachingIt("Play vs Stockfish")
        let start = app.buttons["Start Game"]
        XCTAssertTrue(start.waitForExistence(timeout: 15))
        start.tap()
        XCTAssertTrue(app.staticTexts["Your move"].waitForExistence(timeout: 15))

        // Play 1.e4, wait for Stockfish's reply, resign into review.
        tapSquare("square-e2")
        tapSquare("square-e4")
        let thinking = app.staticTexts["thinking…"]
        if thinking.waitForExistence(timeout: 3) {
            _ = app.staticTexts["Your move"].waitForExistence(timeout: 30)
        }
        let resign = app.buttons["Resign"]
        XCTAssertTrue(resign.waitForExistence(timeout: 10))
        resign.tap()
        let close = app.buttons["Close"]
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        close.tap()
        app.buttons["Review"].tap()

        // The review board appears and analysis starts on its own; the
        // legend shows once the first move is evaluated.
        XCTAssertTrue(app.descendants(matching: .any)["square-e1"].waitForExistence(timeout: 15))
        let analyzing = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH[c] 'Analyzing'")).firstMatch
        let legend = app.staticTexts["Brilliant"]
        if !analyzing.waitForExistence(timeout: 5) {
            XCTAssertTrue(legend.waitForExistence(timeout: 30),
                          "analysis should start automatically")
        }

        // Step to ply 1: 1.e4 landed on e4 and is book, so the board must
        // show the book badge. SwiftUI merges the badge's accessibility
        // label ("Book move") into the square's element, so the assertion
        // is: the e4 square speaks "Book move" (only a book badge does).
        let next = app.buttons["transport-next"]
        XCTAssertTrue(next.waitForExistence(timeout: 10))
        next.tap()
        let badgedSquare = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == 'square-e4' AND label CONTAINS[c] 'book'"))
        if badgedSquare.firstMatch.waitForExistence(timeout: 15) == false {
            dumpTree("book-badge")
            XCTFail("1.e4 is a book move; the e4 square should carry the book badge")
        }
    }

    func testPlayAgainstStockfish() {
        tapButtonReachingIt("Play vs Stockfish")

        // Setup sheet: start the default game (Club, 5 min).
        let start = app.buttons["Start Game"]
        XCTAssertTrue(start.waitForExistence(timeout: 15))
        start.tap()

        // Both player rows appear, the opponent named with its difficulty.
        XCTAssertTrue(app.staticTexts["Stockfish (Club)"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["You"].exists)

        // Play 1.e4: tap the pawn, then its destination.
        app.descendants(matching: .any)["square-e2"].tap()
        app.descendants(matching: .any)["square-e4"].tap()

        // The engine takes its turn: either the thinking indicator shows
        // and then the turn comes back, or (on a fast simulator) it has
        // already replied and "Your move" is simply there.
        let yourMove = app.staticTexts["Your move"]
        let thinking = app.staticTexts["thinking…"]
        if thinking.waitForExistence(timeout: 3) {
            XCTAssertTrue(
                yourMove.waitForExistence(timeout: 30),
                "Stockfish should reply and hand the turn back")
        } else {
            XCTAssertTrue(yourMove.exists, "Stockfish should have replied")
        }
    }

    func testPlayThenReviewTheGame() {
        tapButtonReachingIt("Play vs Stockfish")
        let start = app.buttons["Start Game"]
        XCTAssertTrue(start.waitForExistence(timeout: 15))
        start.tap()
        XCTAssertTrue(app.staticTexts["Your move"].waitForExistence(timeout: 15))

        // Play one move, then resign to end the game.
        tapSquare("square-e2")
        tapSquare("square-e4")
        let thinking = app.staticTexts["thinking…"]
        if thinking.waitForExistence(timeout: 3) {
            _ = app.staticTexts["Your move"].waitForExistence(timeout: 30)
        }
        let resign = app.buttons["Resign"]
        XCTAssertTrue(resign.waitForExistence(timeout: 10))
        resign.tap()

        // The outcome alert appears; dismiss it to reach the controls.
        let close = app.buttons["Close"]
        XCTAssertTrue(close.waitForExistence(timeout: 10),
                      "resigning should show the outcome alert")
        close.tap()

        // The controls offer the review.
        let review = app.buttons["Review"]
        XCTAssertTrue(review.waitForExistence(timeout: 10),
                      "a finished game should offer Review")
        review.tap()

        // The review opens with the board and starts analyzing the played
        // game (the durable proof is the classification legend, which
        // appears as soon as the first moves are evaluated).
        XCTAssertTrue(app.descendants(matching: .any)["square-e1"].waitForExistence(timeout: 15),
                      "the review board should appear")
        let legend = app.staticTexts["Brilliant"]
        let analyzing = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH[c] 'Analyzing'")).firstMatch
        if !analyzing.waitForExistence(timeout: 5) {
            XCTAssertTrue(legend.waitForExistence(timeout: 30),
                          "the played game's analysis should start on its own")
        }
    }

    func testRepertoireDrillsIntoFamily() {
        openAccount()
        tapTab("Repertoire")

        // The seeded games file under their openings; the family rows must
        // render with counts (the drill-down push used to silently go
        // nowhere, so the tap is the real assertion here).
        let bishopRow = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] 'Bishop'")).firstMatch
        XCTAssertTrue(bishopRow.waitForExistence(timeout: 10),
                      "the scholar's-mate game should form a family row")
        bishopRow.tap()

        // The drill-down opens on the family's game list: the pushed view
        // lists the seeded game (the push silently going nowhere is exactly
        // the regression this guards).
        if !text("testuser").waitForExistence(timeout: 10) {
            dumpTree("repertoire-drilldown")
            XCTFail("tapping the family should open its game list")
        }
    }

    func testPuzzlePracticeJourney() {
        openAccount()
        tapTab("Puzzles")

        // The seeded library ships one deterministic puzzle (back-rank
        // mate in one); the Practice button starts a session with it.
        let practice = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH[c] 'Practice'")).firstMatch
        XCTAssertTrue(practice.waitForExistence(timeout: 10),
                      "the seeded puzzle should enable Practice")
        practice.tap()

        let prompt = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS[c] 'find the best move'")).firstMatch
        XCTAssertTrue(prompt.waitForExistence(timeout: 10),
                      "the practice session should open on the puzzle")

        // Solve it: rook a1 to a8, checkmate.
        tapSquare("square-a1")
        tapSquare("square-a8")

        XCTAssertTrue(text("Great find").waitForExistence(timeout: 10),
                      "the mating move should be recognized as the best move")
    }

    /// Tapping a puzzle row in "From Your Games" opens a session on that
    /// puzzle — the rows used to be inert, so tapping one did nothing.
    func testTappingPuzzleRowPlaysThatPuzzle() {
        openAccount()
        tapTab("Puzzles")

        let row = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] 'vs '")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10),
                      "the seeded puzzle row should be tappable")
        row.tap()

        let prompt = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS[c] 'find the best move'")).firstMatch
        if !prompt.waitForExistence(timeout: 10) {
            dumpTree("puzzle-row")
            XCTFail("tapping the row should open the session on that puzzle")
        }
    }

    /// Press-drag a piece from one square to another (the piece follows the
    /// drag; the drop plays the move).
    private func dragSquare(_ from: String, to: String) {
        let source = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@", from)).firstMatch
        let destination = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@", to)).firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 10), "square \(from) should exist")
        XCTAssertTrue(destination.waitForExistence(timeout: 5), "square \(to) should exist")
        source.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.4,
                   thenDragTo: destination.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)))
    }

    func testDragAndDropMoveAgainstStockfish() {
        tapButtonReachingIt("Play vs Stockfish")
        let start = app.buttons["Start Game"]
        XCTAssertTrue(start.waitForExistence(timeout: 15))
        start.tap()
        XCTAssertTrue(app.staticTexts["Your move"].waitForExistence(timeout: 15))

        // Drag the e-pawn two squares instead of tap-tap.
        dragSquare("square-e2", to: "square-e4")

        // The move played and Stockfish answered: the turn comes back.
        let yourMove = app.staticTexts["Your move"]
        let thinking = app.staticTexts["thinking…"]
        if thinking.waitForExistence(timeout: 3) {
            XCTAssertTrue(yourMove.waitForExistence(timeout: 30),
                          "Stockfish should reply after the dragged move")
        } else {
            XCTAssertTrue(yourMove.exists, "Stockfish should have replied")
        }
    }

    func testTrainingPauseEndDialogAndExploration() {
        openAccount()

        // The queen-hang game (ratings 1777/1888): the player blunders on
        // move 5; playback must pause and ask for the improvement.
        let row = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] '1777'")).firstMatch
        if !row.waitForExistence(timeout: 5) {
            let month = app.buttons.matching(
                NSPredicate(format: "label CONTAINS[c] '2024'")).firstMatch
            XCTAssertTrue(month.waitForExistence(timeout: 10))
            month.tap()
        }
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the queen-hang game should be listed")
        row.tap()

        XCTAssertTrue(app.descendants(matching: .any)["square-e1"].waitForExistence(timeout: 15),
                      "the review board should appear")

        // Start playback. The blunder is the game's LAST move, so arriving
        // there fires both the end-of-game dialog and (once the blunder's
        // evaluation lands) the training pause. Dismiss the dialog first.
        let play = app.buttons["transport-play"]
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        play.tap()

        let ok = app.buttons.matching(NSPredicate(format: "label == 'OK'")).firstMatch
        XCTAssertTrue(ok.waitForExistence(timeout: 45),
                      "reaching the end should present the game-end dialog")
        XCTAssertTrue(app.alerts.matching(
            NSPredicate(format: "label CONTAINS[c] 'wins by resignation'")).firstMatch.exists
            || text("wins by resignation").exists,
            "the dialog should say how the game ended")
        ok.tap()

        // The pause on the blunder asks for the improvement.
        let question = text("Try to find a better move")
        XCTAssertTrue(question.waitForExistence(timeout: 30),
                      "playback should pause on the blunder and ask for the improvement")
        XCTAssertTrue(text("You just played Nc3").exists,
                      "the pause should name the player's own move")
        let skip = app.buttons["Skip"]
        XCTAssertTrue(skip.waitForExistence(timeout: 5))
        skip.tap()

        // Past the end: play a move that was never played (knight takes the
        // queen) — it branches into the explored line.
        tapSquare("square-f6")
        tapSquare("square-h5")
        // The explored line's branch marker is a BUTTON whose label
        // contains "↪" (its inner Text is not a separate static-text node).
        let branch = app.buttons.matching(NSPredicate(format: "label CONTAINS '↪'")).firstMatch
        XCTAssertTrue(branch.waitForExistence(timeout: 10),
                      "the explored move should appear as a line below the game tree")
    }

    func testPromotionPickerInExploration() {
        openAccount()

        // The promotion game (both rated 1999) starts from a position with
        // a pawn one step from queuing.
        let row = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] '1999'")).firstMatch
        if !row.waitForExistence(timeout: 5) {
            let month = app.buttons.matching(
                NSPredicate(format: "label CONTAINS[c] '2024'")).firstMatch
            XCTAssertTrue(month.waitForExistence(timeout: 10))
            month.tap()
        }
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the promotion game should be listed")
        row.tap()
        XCTAssertTrue(app.descendants(matching: .any)["square-e1"].waitForExistence(timeout: 15))

        // Branch off the game with king moves (the game's own moves are
        // Kf1/Kd7; play different ones so both branch), then push the pawn.
        tapSquare("square-e1")
        tapSquare("square-d1")
        tapSquare("square-e8")
        tapSquare("square-d8")
        tapSquare("square-a7")
        tapSquare("square-a8")

        // Four promotion candidates share the move: the picker must appear.
        XCTAssertTrue(text("Promote to:").waitForExistence(timeout: 10),
                      "promoting should ask which piece")
        let queen = app.buttons["promote-q"]
        XCTAssertTrue(queen.waitForExistence(timeout: 5))
        queen.tap()

        let branch = app.buttons.matching(NSPredicate(format: "label CONTAINS '↪'")).firstMatch
        XCTAssertTrue(branch.waitForExistence(timeout: 10),
                      "the promoted move should join the explored line")
    }
}
