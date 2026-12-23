import XCTest
@testable import ChessReviewer

/// chess.com API client against a mocked transport: response parsing,
/// error mapping, the retry policy (429 + 5xx), and the archive-walking
/// fetch strategies. No live network.
final class ChessComServiceTests: XCTestCase {
    private var service: ChessComService!

    override func setUp() {
        super.setUp()
        MockURLProtocol.reset()
        service = ChessComService(session: MockURLProtocol.makeSession())
        service.retryDelayScale = 0.001 // retry tests must not sleep for real
    }

    override func tearDown() {
        MockURLProtocol.reset()
        service = nil
        super.tearDown()
    }

    // MARK: Profile

    func testProfileParsesNameAndJoinDate() async throws {
        MockURLProtocol.handler = { _ in
            jsonStub(["name": "MagnusCarlsen", "joined": 1_234_567_890])
        }
        let profile = try await service.profile(username: "MagnusCarlsen")
        XCTAssertEqual(profile?.name, "MagnusCarlsen")
        XCTAssertEqual(profile?.joinedAt, Date(timeIntervalSince1970: 1_234_567_890))
    }

    func testProfileMissingUserReturnsNil() async throws {
        MockURLProtocol.handler = { _ in jsonStub([:], status: 404) }
        let profile = try await service.profile(username: "nobody")
        XCTAssertNil(profile)
    }

    func testServerErrorIsRetriedThenThrown() async {
        MockURLProtocol.handler = { _ in jsonStub([:], status: 503) }
        do {
            _ = try await service.profile(username: "x")
            XCTFail("should throw")
        } catch let error as ChessComService.ServiceError {
            guard case .http(503) = error else {
                return XCTFail("wrong error: \(error)")
            }
        } catch {
            return XCTFail("wrong error type: \(error)")
        }
        // 5xx is transient: initial attempt + 3 retries.
        XCTAssertEqual(MockURLProtocol.requestedURLs.count, 4)
    }

    // MARK: Archives

    func testArchiveURLsParse() async throws {
        MockURLProtocol.handler = { _ in
            jsonStub(["archives": [
                "https://api.chess.com/pub/player/x/games/2024/01",
                "https://api.chess.com/pub/player/x/games/2024/02",
            ]])
        }
        let urls = try await service.archiveURLs(username: "x")
        XCTAssertEqual(urls.count, 2)
        XCTAssertEqual(urls.last?.path, "/pub/player/x/games/2024/02")
    }

    func testArchiveURLsNon200Throws() async {
        MockURLProtocol.handler = { _ in jsonStub([:], status: 403) }
        await assertThrowsHTTP(403) { try await self.service.archiveURLs(username: "x") }
    }

    // MARK: Game parsing

    /// Round-trip a literal through JSONSerialization so numbers arrive as
    /// NSNumber, exactly like parsed API payloads (a Swift `Int` in an `Any`
    /// does not satisfy `as? Double`).
    private func roundTrip(_ object: Any) throws -> [String: Any] {
        let data = try JSONSerialization.data(withJSONObject: object)
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testParseGameMapsAllFields() throws {
        let json = try roundTrip([
            "url": "https://www.chess.com/game/live/123",
            "white": ["username": "alice", "rating": 1500, "result": "win"],
            "black": ["username": "bob", "rating": 1600, "result": "checkmated"],
            "time_control": "600+0",
            "end_time": 1_700_000_000,
            "pgn": "[Event ?]\n\n1. e4 e5 2.Qh5 Nf6 3.Nc3 Nxh5",
        ])
        let game = try XCTUnwrap(ChessComService.parseGame(json))
        XCTAssertEqual(game.id, "https://www.chess.com/game/live/123")
        XCTAssertEqual(game.white, "alice")
        XCTAssertEqual(game.black, "bob")
        XCTAssertEqual(game.whiteRating, 1500)
        XCTAssertEqual(game.result, .whiteWin)
        XCTAssertEqual(game.endReason, "checkmate")
        XCTAssertEqual(game.timeControl, "600+0")
        XCTAssertEqual(game.endTime, Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(game.pgnMoves, ["e4", "e5", "Qh5", "Nf6", "Nc3", "Nxh5"])
    }

    func testParseGameKeepsFenHeaderForChess960() throws {
        // Chess960 games carry their real start position in the PGN's FEN
        // header; dropping it would make the game replay from the standard
        // start and fail.
        let fen = "rnbbqrkn/pppppppp/8/8/8/8/PPPPPPPP/RNBBQKRN w KQkq - 0 1"
        let json = try roundTrip([
            "url": "https://www.chess.com/game/live/960",
            "white": ["username": "alice", "result": "win"],
            "black": ["username": "bob", "result": "resigned"],
            "pgn": "[FEN \"\(fen)\"]\n\n1. d4 d5 2. e3",
        ])
        let game = try XCTUnwrap(ChessComService.parseGame(json))
        XCTAssertEqual(game.startFen, fen)
        XCTAssertEqual(game.pgnMoves, ["d4", "d5", "e3"])
    }

    func testParseGameRejectsIncompleteRecords() {
        XCTAssertNil(ChessComService.parseGame(["url": "https://x"]))
    }

    func testNormalizeResultTable() {
        func result(_ w: String?, _ b: String?) -> GameResult {
            ChessComService.normalizeResult(white: w, black: b)
        }
        XCTAssertEqual(result("win", "checkmated"), .whiteWin)
        XCTAssertEqual(result("checkmated", "win"), .blackWin)
        XCTAssertEqual(result("agreed", "agreed"), .draw)
        XCTAssertEqual(result("stalemate", "stalemate"), .draw)
        XCTAssertEqual(result("repetition", nil), .draw)
        XCTAssertEqual(result("timeout", "win"), .blackWin)
        XCTAssertEqual(result(nil, nil), .unknown)
    }

    func testEndReasonMapping() {
        XCTAssertEqual(ChessComService.endReasonFromOutcomes(white: "resigned", black: "win"), "resigned")
        XCTAssertEqual(ChessComService.endReasonFromOutcomes(white: "win", black: "abandoned"), "abandoned")
        XCTAssertEqual(ChessComService.endReasonFromOutcomes(white: "win", black: "timeout"), "timeout")
        XCTAssertNil(ChessComService.endReasonFromOutcomes(white: "win", black: "win"))
    }

    // MARK: Fetch strategies

    func testFetchRecentWalksArchivesNewestFirst() async throws {
        let base = "https://api.chess.com/pub/player/x/games"
        MockURLProtocol.handler = { request in
            let url = request.url!.absoluteString
            if url.hasSuffix("/archives") {
                return jsonStub(["archives": ["\(base)/2024/01", "\(base)/2024/02", "\(base)/2024/03"]])
            }
            // One game per month, distinguishable by id.
            let month = url.suffix(7)
            let game = self.archiveGame(id: "g\(month)")
            return jsonStub(["games": [game]])
        }
        let games = try await service.fetchRecent(username: "x", count: 1)
        XCTAssertEqual(games.count, 1)
        XCTAssertTrue(games[0].id.hasSuffix("g2024/03"),
                      "the NEWEST archive should be walked first, got \(games[0].id)")
        // Newest archive satisfied the count; older ones are never fetched.
        XCTAssertEqual(MockURLProtocol.requestedURLs.count, 2)
    }

    func testFetchIncrementalIncludesPreviousMonthEarlyInMonth() async throws {
        let base = "https://api.chess.com/pub/player/x/games"
        MockURLProtocol.handler = { request in
            let url = request.url!.absoluteString
            if url.hasSuffix("/archives") {
                return jsonStub(["archives": ["\(base)/2024/01", "\(base)/2024/02"]])
            }
            if url.hasSuffix("2024/02") {
                // chess.com lists the current month before its file exists.
                return jsonStub([:], status: 404)
            }
            return jsonStub(["games": [self.archiveGame(id: "jan")]])
        }
        var components = DateComponents()
        components.year = 2024
        components.month = 2
        components.day = 2 // first days of a month: previous month included
        let now = Calendar(identifier: .gregorian).date(from: components)!
        let games = try await service.fetchIncremental(username: "x", now: now)
        XCTAssertEqual(games.count, 1)
        XCTAssertTrue(games[0].id.hasSuffix("jan"), "got \(games[0].id)")
    }

    func testFetchIncrementalTreatsUnpublishedCurrentMonthAsEmpty() async throws {
        let base = "https://api.chess.com/pub/player/x/games"
        MockURLProtocol.handler = { request in
            let url = request.url!.absoluteString
            if url.hasSuffix("/archives") {
                return jsonStub(["archives": ["\(base)/2024/06"]])
            }
            // The current month is listed but its archive file is not yet.
            return jsonStub([:], status: 404)
        }
        var components = DateComponents()
        components.year = 2024
        components.month = 6
        components.day = 15 // mid-month: only the current month is fetched
        let now = Calendar(identifier: .gregorian).date(from: components)!
        let games = try await service.fetchIncremental(username: "x", now: now)
        XCTAssertTrue(games.isEmpty, "an unpublished month is not an error")
    }

    // MARK: Retry policy

    func testRateLimitRetriesOnceWithBackoff() async throws {
        MockURLProtocol.handler = { _ in
            if MockURLProtocol.requestedURLs.count == 1 {
                return jsonStub([:], status: 429, headers: ["Retry-After": "7"])
            }
            return jsonStub(["name": "x", "joined": 0])
        }
        let profile = try await service.profile(username: "x")
        XCTAssertEqual(profile?.name, "x")
        XCTAssertEqual(MockURLProtocol.requestedURLs.count, 2)
    }

    // MARK: Helpers

    private func archiveGame(id: String) -> [String: Any] {
        [
            "url": "https://www.chess.com/game/live/\(id)",
            "white": ["username": "alice", "result": "win"],
            "black": ["username": "bob", "result": "resigned"],
            "pgn": "1. e4 e5 2.Nf3",
        ]
    }

    private func assertThrowsHTTP(
        _ code: Int,
        _ block: () async throws -> Any
    ) async {
        do {
            _ = try await block()
            XCTFail("should throw")
        } catch let error as ChessComService.ServiceError {
            guard case .http(code) = error else {
                return XCTFail("wrong status in \(error)")
            }
        } catch {
            XCTFail("wrong error type: \(error)")
        }
    }
}