import XCTest
@testable import ChessReviewer

/// Opening-family grouping: classification from the player's perspective,
/// W/D/L accounting, ordering, and the undetermined-result edge cases.
final class OpeningFamiliesTests: XCTestCase {
    private let me = "alice"

    private func game(
        _ id: String,
        white: String = "alice",
        black: String = "bob",
        result: GameResult,
        moves: [String]
    ) -> GameRecord {
        GameRecord(
            id: id, platform: .chesscom, white: white, black: black,
            result: result, pgnMoves: moves)
    }

    func testWhiteGamesGroupByTheirOwnMoves() {
        // White games are named by the deepest recognized line in their
        // first moves, so grouping requires the SAME named line.
        let games = [
            game("a", result: .whiteWin, moves: ["e4", "e5", "Nf3", "Nc6", "Nc3"]),
            game("b", result: .draw, moves: ["e4", "e5", "Nf3", "Nc6", "Nc3", "d4"]),
        ]
        let families = OpeningFamilies.build(games: games, username: me)
        XCTAssertEqual(families.count, 1)
        XCTAssertEqual(families[0].title, "Three Knights")
        XCTAssertEqual(families[0].games.count, 2)
        XCTAssertEqual(families[0].wins, 1)
        XCTAssertEqual(families[0].draws, 1)
        XCTAssertEqual(families[0].losses, 0)
    }

    func testBlackGamesFileUnderThePlayersOwnFirstMove() {
        // The player is Black: the OPPONENT's opening must not name the
        // family; the player's own first move does.
        let games = [
            game("a", white: "bob", black: "alice", result: .blackWin,
                 moves: ["e4", "c5", "Nf3", "Nc6"]),
            game("b", white: "dora", black: "alice", result: .whiteWin,
                 moves: ["d4", "c5", "c4", "e6"]),
        ]
        let families = OpeningFamilies.build(games: games, username: me)
        XCTAssertEqual(families.count, 1, "both are the player's ...c5")
        XCTAssertEqual(families[0].title, "Sicilian Defense as Black")
        // Game a: player is Black and .blackWin — a win.
        // Game b: player is Black and .whiteWin — a loss.
        XCTAssertEqual(families[0].wins, 1)
        XCTAssertEqual(families[0].losses, 1)
        XCTAssertEqual(families[0].draws, 0)
    }

    func testFacingAndPlayingAnOpeningStaySeparate() {
        let games = [
            game("w", result: .whiteWin, moves: ["e4", "e5", "Nf3"]),  // plays 1.e4
            game("f", white: "bob", black: "alice", result: .blackWin,
                 moves: ["e4", "e5", "Nf3", "Nc6"]),                   // faces 1...e5
        ]
        let families = OpeningFamilies.build(games: games, username: me)
        XCTAssertEqual(families.count, 2)
        let keys = Set(families.map(\.key))
        XCTAssertEqual(keys.count, 2, "the color rides in the key")
    }

    func testOrderedBySizeDescending() {
        let games =
            [game("1", result: .draw, moves: ["e4", "e5", "Nf3"])]
            + (0..<3).map { game("d\($0)", result: .draw, moves: ["d4", "d5", "c4", "e6"]) }
        let families = OpeningFamilies.build(games: games, username: me)
        XCTAssertEqual(families.map(\.games.count), [3, 1])
    }

    func testUnknownResultCountsAsGameNotWinDrawLoss() {
        // chess.com's "*" (unfinished/unknown): counted in the family, but
        // not in W/D/L — the row shows it as "?".
        let games = [
            game("a", result: .whiteWin, moves: ["e4", "e5", "Nf3"]),
            game("b", result: .unknown, moves: ["e4", "e5", "Nf3"]),
        ]
        let families = OpeningFamilies.build(games: games, username: me)
        XCTAssertEqual(families.count, 1)
        XCTAssertEqual(families[0].games.count, 2)
        XCTAssertEqual(families[0].wins + families[0].draws + families[0].losses, 1)
        XCTAssertEqual(families[0].unknown, 1)
    }

    func testGameWithoutRecognizedPlayerIsUnknown() {
        // A record whose players don't include the account: grouped (as
        // White by default) but unclassifiable — never counted in W/D/L.
        let games = [game("a", white: "carol", black: "dave", result: .whiteWin,
                          moves: ["e4", "e5", "Nf3"])]
        let families = OpeningFamilies.build(games: games, username: me)
        XCTAssertEqual(families.count, 1)
        XCTAssertEqual(families[0].games.count, 1)
        XCTAssertEqual(families[0].unknown, 1)
    }

    func testFallbackTitlesCarryTheirDominantNamedOpening() {
        // ...d5 is named by its dominant family ("Closed Game as Black",
        // the 1.d4 d5 majority) rather than left as a bare "1...d5"; the
        // dominant-name caption then says what THIS family contains — for
        // an all-vs-e4 family, the Scandinavian.
        let scandi = [
            game("a", white: "bob", black: "alice", result: .whiteWin,
                 moves: ["e4", "d5", "exd5", "Qxd5"]),
            game("b", white: "carol", black: "alice", result: .draw,
                 moves: ["e4", "d5", "Nc3", "e6"]),
        ]
        let families = OpeningFamilies.build(games: scandi, username: me)
        XCTAssertEqual(families.count, 1)
        XCTAssertEqual(families[0].title, "Closed Game as Black")
        XCTAssertEqual(families[0].dominantOpening, "Scandinavian Defense")
        XCTAssertEqual(families[0].dominantOpeningCount, 2)

        // A mixed family names its majority.
        let mixed = scandi + [game("c", white: "dora", black: "alice", result: .blackWin,
                                   moves: ["d4", "d5", "c4", "e6"])]
        let mixedFamilies = OpeningFamilies.build(games: mixed, username: me)
        XCTAssertEqual(mixedFamilies.count, 1)
        XCTAssertEqual(mixedFamilies[0].dominantOpening, "Scandinavian Defense")
        XCTAssertEqual(mixedFamilies[0].dominantOpeningCount, 2)

        // b6 vs e4 is the Owen's Defense in the table.
        let owen = [game("d", white: "bob", black: "alice", result: .draw,
                         moves: ["e4", "b6", "Nc3", "Bb7"])]
        let owenFamilies = OpeningFamilies.build(games: owen, username: me)
        XCTAssertEqual(owenFamilies.first?.dominantOpening, "Owen's Defense")
    }

    func testNamedFamiliesDoNotRepeatThemselvesInCaptions() {
        // "Sicilian Defense as Black" is already named; its dominant name
        // matches, so the row suppresses the caption (dominant == title).
        let games = [game("a", white: "bob", black: "alice", result: .whiteWin,
                          moves: ["e4", "c5", "Nf3", "Nc6"])]
        let families = OpeningFamilies.build(games: games, username: me)
        XCTAssertEqual(families.first?.title, "Sicilian Defense as Black")
        XCTAssertEqual(families.first?.dominantOpening, "Sicilian Defense")
    }

    func testMoveslessGamesAreSkipped() {
        let games = [game("a", result: .draw, moves: [])]
        XCTAssertTrue(OpeningFamilies.build(games: games, username: me).isEmpty)
    }

    func testShortGamesAreNotOpenings() {
        // An opening needs at least TWO MOVES BY THE PLAYER: for White that
        // is ply 3, for Black ply 4. Aborted and instant-resign games must
        // not clutter the repertoire.
        let tooShort = [
            game("a", result: .whiteWin, moves: ["e4"]),
            game("b", result: .blackWin, moves: ["e4", "d5"]),
            game("c", white: "bob", black: "alice", result: .draw,
                 moves: ["d4"]),
            game("d", white: "bob", black: "alice", result: .draw,
                 moves: ["d4", "d5"]),
            // One Black move only (ply 3): still too short for Black.
            game("e", white: "bob", black: "alice", result: .draw,
                 moves: ["e4", "d5", "Nf3"]),
        ]
        XCTAssertTrue(OpeningFamilies.build(games: tooShort, username: me).isEmpty)

        // Three plies is enough for White (two White moves).
        let whiteEnough = [game("f", result: .whiteWin, moves: ["e4", "e5", "Nf3"])]
        XCTAssertEqual(OpeningFamilies.build(games: whiteEnough, username: me).count, 1)

        // Four plies is the minimum for Black (two Black moves).
        let blackEnough = [game("g", white: "bob", black: "alice", result: .draw,
                                moves: ["e4", "d5", "Nf3", "Nf6"])]
        XCTAssertEqual(OpeningFamilies.build(games: blackEnough, username: me).count, 1)
    }
}