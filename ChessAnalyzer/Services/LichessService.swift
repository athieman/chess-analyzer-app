import Foundation

/// Lichess public API client (no auth needed for public game data).
///
/// Endpoints:
/// - `GET /api/user/{username}` — profile existence + creation date
/// - `GET /api/games/user/{username}` — NDJSON game stream with `pgnInJson`,
///   paginated with `since` (YYYY-MM-DD) and `max`.
struct LichessService {
    /// Lichess `status` values that mean a draw (no `winner` field).
    static let lichessDrawStatuses: Set<String> = [
        "agreed", "repetition", "insufficient", "50move", "timevsinsufficient",
        "materialdraw", "bughousepartnerdraw", "oldTimevsInsufficient",
    ]

    /// Normalize a Lichess `status` to the shared end-of-game reason keys.
    ///
    /// The live API's status vocabulary (verified against real streams):
    /// `resign`, `mate`, `outoftime`, `draw`, `stalemate`, `noStart`,
    /// `variantEnd`, plus the rarer agreed/repetition/… ends. The older
    /// spellings ("checkmated"/"resigned"/"timeout") never actually appear
    /// in Lichess streams — games ended by mate, resignation, or the flag
    /// used to come through with no end reason at all.
    static func endReasonFromStatus(_ status: String?) -> String? {
        guard let status else { return nil }
        switch status {
        case "mate", "checkmated": return "checkmate"
        case "resign", "resigned": return "resigned"
        case "outoftime", "timeout": return "timeout"
        case "noStart": return "aborted"
        case "lose", "abandoned": return "abandoned"
        case "stalemate": return "stalemate"
        case "agreed": return "agreement"
        case "repetition": return "repetition"
        case "insufficient", "materialdraw": return "insufficientMaterial"
        case "50move": return "fiftyMoves"
        case "timevsinsufficient", "oldTimevsInsufficient": return "timeVsInsufficient"
        case "bughousepartnerdraw": return "bughousePartnerDraw"
        case "threecheck": return "threeCheck"
        case "kingofthehill": return "kingOfTheHill"
        case "cheat", "cheated": return "cheat"
        default: return nil
        }
    }

    enum ServiceError: LocalizedError {
        case notFound(String)
        case http(Int)

        var errorDescription: String? {
            switch self {
            case .notFound(let user): return "No Lichess user named “\(user)”."
            case .http(let code): return "Lichess returned HTTP \(code)."
            }
        }
    }

    static let apiBase = "https://lichess.org"

    /// Injectable for tests (mock URLProtocol session); production uses the
    /// shared session.
    var session: URLSession = .shared
    /// Multiplies retry backoff sleeps so tests do not wait real seconds.
    var retryDelayScale: Double = 1

    private static let isoWithFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let isoPlain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    /// Lichess timestamps appear as ISO-8601 strings (games stream) or as
    /// epoch milliseconds (user API); handle both.
    private static func date(from value: Any?) -> Date? {
        switch value {
        case let string as String:
            return isoWithFractional.date(from: string) ?? isoPlain.date(from: string)
        case let millis as Double:
            return Date(timeIntervalSince1970: millis / 1000)
        case let millis as Int:
            return Date(timeIntervalSince1970: TimeInterval(millis) / 1000)
        default:
            return nil
        }
    }

    private static func dayString(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = TimeZone(identifier: "UTC")
        return f.string(from: date)
    }

    // MARK: Profile

    /// Returns the account's display name and creation date, or nil if the
    /// user does not exist. Throws on transport/HTTP errors.
    func profile(username: String) async throws -> (name: String, createdAt: Date)? {
        var request = URLRequest(url: URL(string: "\(Self.apiBase)/api/user/\(username.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? username)")!)
        request.setValue("chess-analyzer-app/1.0", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ServiceError.http(-1) }
        switch http.statusCode {
        case 200:
            guard
                let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                let createdAt = Self.date(from: json["createdAt"])
            else { throw ServiceError.http(200) }
            // Some accounts lack a display name; fall back to the handle.
            let name = json["name"] as? String ?? username
            return (name, createdAt)
        case 404:
            return nil
        default:
            throw ServiceError.http(http.statusCode)
        }
    }

    // MARK: Games

    /// Fetch one page of up to `max` games finished on/after `since`
    /// (newest first). `since == nil` means "as far back as the API gives".
    func fetchGames(username: String, since: Date? = nil, max: Int = 100) async throws -> [GameRecord] {
        var components = URLComponents(string: "\(Self.apiBase)/api/games/user/\(username.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? username)")!
        var query = [
            URLQueryItem(name: "max", value: String(max)),
            URLQueryItem(name: "pgnInJson", value: "true"),
            URLQueryItem(name: "clocks", value: "false"),
            URLQueryItem(name: "evals", value: "false"),
            URLQueryItem(name: "opening", value: "true"),
            URLQueryItem(name: "moves", value: "true"),
        ]
        if let since {
            query.append(URLQueryItem(name: "since", value: Self.dayString(since)))
        }
        components.queryItems = query

        var request = URLRequest(url: components.url!)
        request.setValue("chess-analyzer-app/1.0", forHTTPHeaderField: "User-Agent")
        // Without this Accept header the API answers with concatenated PGN text
        // instead of the NDJSON stream we parse.
        request.setValue("application/x-ndjson", forHTTPHeaderField: "Accept")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ServiceError.http(-1) }
        if http.statusCode == 429 {
            // One polite retry after the requested delay.
            let retryAfter = http.value(forHTTPHeaderField: "Retry-After").flatMap { Int($0) } ?? 5
            try await Task.sleep(nanoseconds: UInt64(Double(retryAfter) * retryDelayScale) * 1_000_000_000)
            let (retryData, retryResponse) = try await session.data(for: request)
            guard let retryHttp = retryResponse as? HTTPURLResponse else { throw ServiceError.http(-1) }
            guard retryHttp.statusCode == 200 else { throw ServiceError.http(retryHttp.statusCode) }
            return Self.parseGamesNDJSON(retryData)
        }
        guard http.statusCode == 200 else { throw ServiceError.http(http.statusCode) }
        return Self.parseGamesNDJSON(data)
    }

    /// Parse the NDJSON game stream into records.
    static func parseGamesNDJSON(_ data: Data) -> [GameRecord] {
        var games: [GameRecord] = []
        let text = String(data: data, encoding: .utf8) ?? ""
        for line in text.split(whereSeparator: \.isNewline) {
            guard let lineData = line.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                  let id = json["id"] as? String else { continue }

            let players = json["players"] as? [String: Any]
            let whiteInfo = players?["white"] as? [String: Any]
            let blackInfo = players?["black"] as? [String: Any]
            let whiteUser = whiteInfo?["user"] as? [String: Any]
            let blackUser = blackInfo?["user"] as? [String: Any]
            let isAnon = { (info: [String: Any]?) -> Bool in
                (info?["user"] as? [String: Any])?["anonymous"] as? Bool ?? false
            }

            let white = (whiteUser?["name"] as? String) ?? (isAnon(whiteInfo) ? "Anonymous" : "?")
            let black = (blackUser?["name"] as? String) ?? (isAnon(blackInfo) ? "Anonymous" : "?")

            var result: GameResult = .unknown
            if let winner = json["winner"] as? String {
                result = winner == "white" ? .whiteWin : .blackWin
            } else if let status = json["status"] as? String {
                // Lichess reports many draw flavours; anything not a win or
                // a recognized draw end is left unknown on purpose.
                if status == "draw" || status == "stalemate"
                    || Self.lichessDrawStatuses.contains(status) {
                    result = .draw
                }
            }
            let endReason = Self.endReasonFromStatus(json["status"] as? String)

            let pgn = json["pgn"] as? String
            let parsed = pgn.map { parsePgn(text: $0) }
            let moves = parsed?.moves ?? []
            // Chess960 and other setup positions carry the real start in the
            // PGN's FEN header; without it the game replays from the standard
            // start and fails.
            let startFen = parsed?.headers["FEN"]

            games.append(GameRecord(
                id: id,
                platform: .lichess,
                url: "https://lichess.org/\(id)",
                white: white,
                black: black,
                whiteRating: (whiteInfo?["rating"] as? Int),
                blackRating: (blackInfo?["rating"] as? Int),
                result: result,
                timeControl: json["speed"] as? String,
                endTime: Self.date(from: json["lastMoveAt"]) ?? Self.date(from: json["createdAt"]),
                startFen: startFen,
                pgnMoves: moves,
                endReason: endReason
            ))
        }
        return games
    }
}
/// The slice of LichessService the app actually uses — injected into
/// AppModel so tests can substitute a fake without any network.
protocol LichessFetching: Sendable {
    func profile(username: String) async throws -> (name: String, createdAt: Date)?
    func fetchGames(username: String, since: Date?, max: Int) async throws -> [GameRecord]
}

extension LichessService: LichessFetching {}
