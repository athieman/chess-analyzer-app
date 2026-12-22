import Foundation

/// chess.com public API client (no auth needed for public game data).
///
/// Endpoints:
/// - `GET /pub/player/{username}` — profile existence + join date
/// - `GET /pub/player/{username}/games/archives` — list of monthly archive URLs
/// - `GET {archiveURL}` — one month of games (PGN + player metadata per game)
///
/// Requests are serial (paced by network latency, well under chess.com's
/// documented rate limit); HTTP 429/5xx responses are retried with
/// backoff and honour `Retry-After` as a safety net.
struct ChessComService {
    /// Injectable for tests (mock URLProtocol session); production uses the
    /// shared session.
    var session: URLSession = .shared
    /// Multiplies retry backoff sleeps so tests do not wait real seconds.
    var retryDelayScale: Double = 1

    enum ServiceError: LocalizedError {
        case notFound(String)
        case http(Int)

        var errorDescription: String? {
            switch self {
            case .notFound(let user): return "No chess.com user named “\(user)”."
            case .http(let code): return "chess.com returned HTTP \(code)."
            }
        }
    }

    static let apiBase = "https://api.chess.com/pub"

    // MARK: Profile

    func profile(username: String) async throws -> (name: String, joinedAt: Date)? {
        let (data, response) = try await get("\(Self.apiBase)/player/\(username)")
        switch response.statusCode {
        case 200:
            guard
                let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                let name = json["name"] as? String ?? json["username"] as? String,
                // The API field is `joined` (unix seconds); `joined_at` is accepted
                // as a fallback for API revisions that rename it.
                let joined = (json["joined"] as? Double) ?? (json["joined_at"] as? Double)
            else { throw ServiceError.http(200) }
            return (name, Date(timeIntervalSince1970: joined))
        case 404:
            return nil
        default:
            throw ServiceError.http(response.statusCode)
        }
    }

    // MARK: Archives

    /// All monthly archive URLs, oldest first.
    func archiveURLs(username: String) async throws -> [URL] {
        let (data, response) = try await get("\(Self.apiBase)/player/\(username)/games/archives")
        guard response.statusCode == 200 else { throw ServiceError.http(response.statusCode) }
        guard
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let archives = json["archives"] as? [String]
        else { throw ServiceError.http(200) }
        return archives.compactMap(URL.init(string:))
    }

    /// Fetch one month archive into game records.
    func fetchArchive(_ url: URL) async throws -> [GameRecord] {
        let (data, response) = try await get(url.absoluteString)
        guard response.statusCode == 200 else { throw ServiceError.http(response.statusCode) }
        guard
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let games = json["games"] as? [[String: Any]]
        else { throw ServiceError.http(200) }
        return games.compactMap(Self.parseGame)
    }

    /// Parse one archive game object.
    static func parseGame(_ json: [String: Any]) -> GameRecord? {
        guard let urlString = json["url"] as? String,
              let whiteInfo = json["white"] as? [String: Any],
              let blackInfo = json["black"] as? [String: Any],
              let whiteName = whiteInfo["username"] as? String,
              let blackName = blackInfo["username"] as? String
        else { return nil }

        let pgn = json["pgn"] as? String
        let parsed = pgn.map { parsePgn(text: $0) }
        let moves = parsed?.moves ?? []
        // Chess960 (and other setup positions) carry the real start position
        // in the PGN's FEN header; without it the game replays from the
        // standard start and fails.
        let startFen = parsed?.headers["FEN"]
        let result = normalizeResult(
            white: whiteInfo["result"] as? String,
            black: blackInfo["result"] as? String
        )
        let endReason = endReasonFromOutcomes(
            white: whiteInfo["result"] as? String,
            black: blackInfo["result"] as? String
        )

        return GameRecord(
            id: urlString,
            platform: .chesscom,
            url: urlString,
            white: whiteName,
            black: blackName,
            whiteRating: whiteInfo["rating"] as? Int,
            blackRating: blackInfo["rating"] as? Int,
            result: result,
            timeControl: json["time_control"] as? String,
            endTime: (json["end_time"] as? Double).map(Date.init(timeIntervalSince1970:)),
            startFen: startFen,
            pgnMoves: moves,
            endReason: endReason
        )
    }

    /// Normalize per-player outcome strings to one end-of-game reason.
    static func endReasonFromOutcomes(white: String?, black: String?) -> String? {
        func has(_ outcome: String) -> Bool {
            white == outcome || black == outcome
        }
        if has("checkmated") { return "checkmate" }
        if has("resigned") { return "resigned" }
        if has("timeout") { return "timeout" }
        if has("abandoned") { return "abandoned" }
        // Voided game: neither player finished it and it will never resume.
        if has("aborted") { return "aborted" }
        if has("stalemate") { return "stalemate" }
        if has("insufficient") { return "insufficientMaterial" }
        if has("agreed") { return "agreement" }
        if has("repetition") { return "repetition" }
        if has("50move") { return "fiftyMoves" }
        if has("timevsinsufficient") { return "timeVsInsufficient" }
        if has("bughousepartnerdraw") { return "bughousePartnerDraw" }
        if has("kingofthehill") { return "kingOfTheHill" }
        if has("threecheck") { return "threeCheck" }
        if has("cheat") { return "cheat" }
        return nil
    }

    /// chess.com records per-player outcome strings; normalise to the game
    /// result from White's perspective.
    static func normalizeResult(white: String?, black: String?) -> GameResult {
        if white == "win" || white == "kingofthehill" { return .whiteWin }
        if black == "win" || black == "kingofthehill" { return .blackWin }
        let drawOutcomes: Set<String> = [
            "agreed", "repetition", "stalemate", "insufficient", "50move",
            "timevsinsufficient", "bughousepartnerdraw", "draw",
        ]
        if let white, drawOutcomes.contains(white) { return .draw }
        // Variant ends we don't enumerate: any outcome naming a draw counts.
        if [white, black].contains(where: { $0?.lowercased().contains("draw") ?? false }) {
            return .draw
        }
        let lossOutcomes: Set<String> = [
            "checkmated", "resigned", "timeout", "abandoned", "cheat",
        ]
        if let white, lossOutcomes.contains(white) { return .blackWin }
        if let black, lossOutcomes.contains(black) { return .whiteWin }
        return .unknown
    }

    // MARK: High-level fetches

    /// The most recent `count` games, walking archives backwards.
    func fetchRecent(username: String, count: Int = 100) async throws -> [GameRecord] {
        let archives = try await archiveURLs(username: username)
        var collected: [GameRecord] = []
        for url in archives.reversed() {
            if collected.count >= count { break }
            let games = try await fetchArchive(url)
            collected.append(contentsOf: games)
        }
        return Array(collected.prefix(max(count, 0)))
    }

    /// Every game from `sinceMonth` (inclusive, by archive URL month) onward.
    func fetchAll(username: String, since: Date?) async throws -> [GameRecord] {
        let archives = try await archiveURLs(username: username)
        var games: [GameRecord] = []
        let calendar = Calendar(identifier: .gregorian)
        for url in archives {
            if let since, let archiveMonth = Self.month(of: url), archiveMonth < calendar.date(from: calendar.dateComponents([.year, .month], from: since))! {
                continue
            }
            games.append(contentsOf: try await fetchArchive(url))
        }
        return games
    }

    /// Games likely new since the last sync: the current month plus the
    /// previous month when we are in the first days of a new one.
    func fetchIncremental(username: String, now: Date = Date()) async throws -> [GameRecord] {
        let archives = try await archiveURLs(username: username)
        guard let newest = archives.last else { return [] }
        var urls = [newest]
        let calendar = Calendar(identifier: .gregorian)
        let day = calendar.component(.day, from: now)
        if day <= 3, let previous = archives.dropLast().last {
            urls.append(previous)
        }
        var games: [GameRecord] = []
        var succeeded = 0
        var lastError: Error?
        for url in urls {
            do {
                games.append(contentsOf: try await fetchArchive(url))
                succeeded += 1
            } catch ServiceError.http(404) {
                // chess.com lists the current month before its archive file
                // exists; a 404 there means "not published yet", not a
                // failure — an empty sync is the right outcome.
                continue
            } catch {
                lastError = error
            }
        }
        if succeeded == 0, let lastError { throw lastError }
        return games
    }

    /// Month component of an archive URL ending in .../games/2024/03.
    static func month(of url: URL) -> Date? {
        let parts = url.pathComponents
        guard parts.count >= 2,
              let year = Int(parts[parts.count - 2]),
              let monthNumber = Int(parts[parts.count - 1]) else { return nil }
        var components = DateComponents()
        components.year = year
        components.month = monthNumber
        components.day = 1
        return Calendar(identifier: .gregorian).date(from: components)
    }

    // MARK: HTTP

    private struct HTTPResponse {
        var statusCode: Int
    }

    /// Server-side failures the API produces under load; worth retrying.
    private static let transientStatuses: Set<Int> = [500, 502, 503, 504]

    private func get(_ urlString: String) async throws -> (Data, HTTPResponse) {
        var request = URLRequest(url: URL(string: urlString)!)
        request.setValue("chess-analyzer-app/1.0", forHTTPHeaderField: "User-Agent")

        var delayNs: UInt64 = 0
        var last: (Data, HTTPResponse)?
        // Retry 429 (honouring Retry-After) and transient 5xx a few times;
        // chess.com serves both under load and one bad response used to
        // abort whole downloads.
        for attempt in 0..<4 {
            if delayNs > 0 { try await Task.sleep(nanoseconds: UInt64(Double(delayNs) * retryDelayScale)) }
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw ServiceError.http(-1) }
            last = (data, HTTPResponse(statusCode: http.statusCode))

            if http.statusCode == 429 {
                let retryAfter = http.value(forHTTPHeaderField: "Retry-After").flatMap { Int($0) } ?? 10
                delayNs = UInt64(max(retryAfter, 2)) * 1_000_000_000
            } else if Self.transientStatuses.contains(http.statusCode), attempt < 3 {
                delayNs = 3_000_000_000
            } else {
                return last!
            }
        }
        return last!
    }
}
/// The slice of ChessComService the app actually uses — injected into
/// AppModel so tests can substitute a fake without any network.
protocol ChessComFetching: Sendable {
    func profile(username: String) async throws -> (name: String, joinedAt: Date)?
    func archiveURLs(username: String) async throws -> [URL]
    func fetchArchive(_ url: URL) async throws -> [GameRecord]
    func fetchIncremental(username: String, now: Date) async throws -> [GameRecord]
}

extension ChessComService: ChessComFetching {}
