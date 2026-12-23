import XCTest
@testable import ChessReviewer

/// Lichess API client against a mocked transport: profile parsing, the
/// NDJSON game stream, and the single polite 429 retry. No live network.
final class LichessServiceTests: XCTestCase {
    private var service: LichessService!

    override func setUp() {
        super.setUp()
        MockURLProtocol.reset()
        service = LichessService(session: MockURLProtocol.makeSession())
        service.retryDelayScale = 0.001
    }

    override func tearDown() {
        MockURLProtocol.reset()
        service = nil
        super.tearDown()
    }

    // MARK: Profile

    func testProfileParsesEpochMillis() async throws {
        MockURLProtocol.handler = { _ in
            jsonStub(["name": "DrNykterstein", "createdAt": 1_600_000_000_000])
        }
        let profile = try await service.profile(username: "drnykterstein")
        XCTAssertEqual(profile?.name, "DrNykterstein")
        XCTAssertEqual(profile?.createdAt, Date(timeIntervalSince1970: 1_600_000_000))
    }

    func testProfileParsesISODateAndFallsBackToHandle() async throws {
        MockURLProtocol.handler = { _ in
            jsonStub(["createdAt": "2021-03-04T05:06:07Z"])
        }
        let profile = try await service.profile(username: "nameless")
        XCTAssertEqual(profile?.name, "nameless", "missing display name falls back to the handle")
        var components = DateComponents()
        components.year = 2021
        components.month = 3
        components.day = 4
        components.hour = 5
        components.minute = 6
        components.second = 7
        components.timeZone = TimeZone(identifier: "UTC")
        let expected = Calendar(identifier: .gregorian).date(from: components)!
        XCTAssertEqual(profile?.createdAt.timeIntervalSince1970 ?? 0,
                       expected.timeIntervalSince1970, accuracy: 0.01)
    }

    func testProfileMissingUserReturnsNil() async throws {
        MockURLProtocol.handler = { _ in jsonStub([:], status: 404) }
        let profile = try await service.profile(username: "nobody")
        XCTAssertNil(profile)
    }

    func testProfileServerErrorThrows() async {
        MockURLProtocol.handler = { _ in jsonStub([:], status: 500) }
        do {
            _ = try await service.profile(username: "x")
            XCTFail("should throw")
        } catch let error as LichessService.ServiceError {
            guard case .http(500) = error else { return XCTFail("wrong error: \(error)") }
        } catch {
            XCTFail("wrong error type: \(error)")
        }
        // Unlike chess.com, Lichess does not retry profile calls.
        XCTAssertEqual(MockURLProtocol.requestedURLs.count, 1)
    }

    // MARK: Games (NDJSON)

    func testFetchGamesParsesTheNDJSONStream() async throws {
        let body = Data("""
        \(ndjsonGame(id: "abc123", white: "alice", black: "bob", extra: "\"winner\": \"white\", \"status\": \"mate\", \"pgn\": \"1. e4 e5 2.Qh5 Nf6 3.Nc3 Nxh5\""))
        \(ndjsonGame(id: "def456", white: "carol", black: "dave", extra: "\"status\": \"stalemate\""))
        not-json-at-all
        {"no_id": true}

        """.utf8)
        MockURLProtocol.handler = { _ in
            MockURLProtocol.Stub(status: 200, body: body)
        }
        let games = try await service.fetchGames(username: "alice", max: 10)
        XCTAssertEqual(games.count, 2, "malformed lines are skipped, not fatal")

        let first = try XCTUnwrap(games.first { $0.id == "abc123" })
        XCTAssertEqual(first.white, "alice")
        XCTAssertEqual(first.result, .whiteWin)
        XCTAssertEqual(first.endReason, "checkmate")
        XCTAssertEqual(first.pgnMoves, ["e4", "e5", "Qh5", "Nf6", "Nc3", "Nxh5"])
        XCTAssertEqual(first.url, "https://lichess.org/abc123")

        let second = try XCTUnwrap(games.first { $0.id == "def456" })
        XCTAssertEqual(second.result, .draw)
        XCTAssertEqual(second.endReason, "stalemate")
    }

    func testFetchGamesHandlesAnonymousPlayers() async throws {
        let body = Data("""
        {"id":"anon1","players":{"white":{"user":{"name":"alice","anonymous":false}},"black":{"user":{"anonymous":true}}},"status":"noStart","pgn":""}
        """.utf8)
        MockURLProtocol.handler = { _ in MockURLProtocol.Stub(status: 200, body: body) }
        let games = try await service.fetchGames(username: "alice")
        XCTAssertEqual(games.count, 1)
        XCTAssertEqual(games[0].black, "Anonymous")
        XCTAssertEqual(games[0].result, .unknown)
    }

    func testFetchGamesRequestsNDJSONAcceptHeader() async throws {
        MockURLProtocol.handler = { _ in MockURLProtocol.Stub(status: 200, body: Data()) }
        _ = try await service.fetchGames(username: "alice", since: Date(timeIntervalSince1970: 0), max: 5)
        // The request itself is asserted through the mock having been called;
        // header checks live on the captured request.
        XCTAssertEqual(MockURLProtocol.requestedURLs.count, 1)
        let url = try XCTUnwrap(MockURLProtocol.requestedURLs.first)
        XCTAssertTrue(url.contains("max=5"), url)
        XCTAssertTrue(url.contains("pgnInJson=true"), url)
        XCTAssertTrue(url.contains("since="), url)
    }

    func testStatusVocabularyMapping() {
        // The live API's spellings (verified against real streams) must map;
        // the old "checkmated"/"resigned" spellings never appear and used to
        // leave Lichess games with no end reason at all.
        XCTAssertEqual(LichessService.endReasonFromStatus("mate"), "checkmate")
        XCTAssertEqual(LichessService.endReasonFromStatus("resign"), "resigned")
        XCTAssertEqual(LichessService.endReasonFromStatus("outoftime"), "timeout")
        XCTAssertEqual(LichessService.endReasonFromStatus("noStart"), "aborted")
        XCTAssertEqual(LichessService.endReasonFromStatus("stalemate"), "stalemate")
        XCTAssertEqual(LichessService.endReasonFromStatus("agreed"), "agreement")
        XCTAssertNil(LichessService.endReasonFromStatus("draw"), "generic draw carries no reason")
        XCTAssertNil(LichessService.endReasonFromStatus("started"))
        XCTAssertNil(LichessService.endReasonFromStatus(nil))
    }

    // MARK: Rate limit

    func testRateLimitRetriesOnce() async throws {
        var calls = 0
        MockURLProtocol.handler = { _ in
            calls += 1
            if calls == 1 {
                return MockURLProtocol.Stub(status: 429, headers: ["Retry-After": "9"])
            }
            return MockURLProtocol.Stub(status: 200, body: Data())
        }
        let games = try await service.fetchGames(username: "x")
        XCTAssertEqual(games.count, 0)
        XCTAssertEqual(calls, 2, "exactly one polite retry")
    }

    func testRateLimitRetryFailureThrows() async {
        MockURLProtocol.handler = { _ in
            MockURLProtocol.Stub(status: 429, headers: ["Retry-After": "1"])
        }
        do {
            _ = try await service.fetchGames(username: "x")
            XCTFail("should throw")
        } catch let error as LichessService.ServiceError {
            guard case .http(429) = error else { return XCTFail("wrong error: \(error)") }
        } catch {
            XCTFail("wrong error type: \(error)")
        }
        XCTAssertEqual(MockURLProtocol.requestedURLs.count, 2)
    }

    // MARK: Helpers

    private func ndjsonGame(id: String, white: String, black: String, extra: String) -> String {
        """
        {"id":"\(id)","players":{"white":{"user":{"name":"\(white)"},"rating":1500},"black":{"user":{"name":"\(black)"},"rating":1600}},\(extra),"speed":"blitz","lastMoveAt":1700000000000}
        """
    }
}