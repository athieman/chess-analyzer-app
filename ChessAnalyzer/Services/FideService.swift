import Foundation

/// Client for FIDE's public tournament pages.
///
/// FIDE has no games API and no central games database: a tournament that
/// publishes games links to a PGN file from its tournament information page
/// (only norm events and major opens are required to publish). Import is
/// therefore two steps — fetch the information page for an event code,
/// follow the PGN link's token, download the file, and parse the games.
/// The pages are plain HTML; if FIDE ever changes the link pattern, the
/// errors here say so plainly instead of failing silently.
struct FideService {
    enum ServiceError: LocalizedError {
        case notFound(String)
        case noPgn(String)
        case http(Int)

        var errorDescription: String? {
            switch self {
            case .notFound(let code):
                return "No FIDE event with code \(code)."
            case .noPgn(let code):
                return "FIDE does not publish games for event \(code). Only some tournaments — norm events and major opens — publish PGN files."
            case .http(let status):
                return "FIDE returned HTTP \(status)."
            }
        }
    }

    private static let base = "https://ratings.fide.com"
    /// FIDE serves the pages to ordinary browsers; a plain default client
    /// agent occasionally draws a redirect, so identify as a browser.
    private static let userAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148"

    /// Fetch a tournament's games and name by FIDE event code.
    func fetchTournament(code: String) async throws -> (name: String?, games: [GameRecord]) {
        let page = try await informationPage(code: code)
        guard let token = Self.pgnToken(in: page) else {
            throw ServiceError.noPgn(code)
        }
        let (data, response) = try await Self.get("\(Self.base)/view_pgn.php?code=\(token)&download=1")
        guard response.statusCode == 200 else { throw ServiceError.http(response.statusCode) }
        var text = String(decoding: data, as: UTF8.self)
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() } // the files carry a BOM
        return Self.parse(tournamentPGN: text, eventCode: code)
    }

    /// Check that a code names a real event with games available, without
    /// downloading the PGN (add-tournament validation).
    func verify(code: String) async throws {
        let page = try await informationPage(code: code)
        guard Self.pgnToken(in: page) != nil else {
            throw ServiceError.noPgn(code)
        }
    }

    private func informationPage(code: String) async throws -> String {
        let (data, response) = try await Self.get("\(Self.base)/tournament_information.phtml?event=\(code)")
        guard response.statusCode == 200 else { throw ServiceError.http(response.statusCode) }
        let page = String(decoding: data, as: UTF8.self)
        // A real event page names the event code; anything else (a redirect
        // landing on the homepage, an error page) is "not found".
        guard page.contains("Event code") else { throw ServiceError.notFound(code) }
        return page
    }

    private static func get(_ url: String) async throws -> (Data, HTTPURLResponse) {
        guard let url = URL(string: url) else { throw ServiceError.http(0) }
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ServiceError.http(0) }
        return (data, http)
    }

    /// The PGN link's opaque token: view_pgn.php?code=<token>&download=1.
    private static func pgnToken(in page: String) -> String? {
        guard let range = page.range(of: "view_pgn.php?code=") else { return nil }
        let token = page[range.upperBound...].prefix { $0.isLetter || $0.isNumber }
        return token.isEmpty ? nil : String(token)
    }

    /// Split a multi-game PGN file and parse each game.
    static func parse(tournamentPGN text: String, eventCode: String) -> (name: String?, games: [GameRecord]) {
        // FIDE serves CRLF line endings; header lines ending in "\r]" would
        // otherwise fail the bracket check and silently drop every game.
        let text = text.replacingOccurrences(of: "\r\n", with: "\n")

        // Every game starts at its [Event header line.
        var blocks: [String] = []
        var current: [String] = []
        for line in text.components(separatedBy: "\n") {
            if line.hasPrefix("[Event ") && !current.isEmpty {
                blocks.append(current.joined(separator: "\n"))
                current = []
            }
            current.append(line)
        }
        if !current.isEmpty { blocks.append(current.joined(separator: "\n")) }

        var name: String?
        var games: [GameRecord] = []
        for block in blocks {
            let headers = headerValues(in: block)
            guard let white = headers["White"], let black = headers["Black"],
                  let resultText = headers["Result"] else { continue }
            if name == nil { name = headers["Event"] }
            let round = headers["Round"] ?? ""
            let result: GameResult
            switch resultText {
            case "1-0": result = .whiteWin
            case "0-1": result = .blackWin
            case "1/2-1/2": result = .draw
            default: result = .unknown
            }
            // The engine's PGN parser turns the block into clean SAN moves.
            let moves = parsePgn(text: block).moves
            games.append(GameRecord(
                id: "fide:\(eventCode):\(round):\(white)",
                platform: .fide,
                url: "\(base)/tournament_information.phtml?event=\(eventCode)",
                white: white,
                black: black,
                whiteRating: headers["WhiteElo"].flatMap(Int.init),
                blackRating: headers["BlackElo"].flatMap(Int.init),
                result: result,
                timeControl: nil,
                endTime: headers["Date"].flatMap(gameDate),
                startFen: nil,
                pgnMoves: moves,
                endReason: nil))
        }
        return (name, games)
    }

    private static func headerValues(in block: String) -> [String: String] {
        var values: [String: String] = [:]
        for line in block.components(separatedBy: "\n") {
            guard line.hasPrefix("["), line.hasSuffix("]") else { continue }
            let inner = line.dropFirst().dropLast()
            guard let space = inner.firstIndex(of: " ") else { continue }
            let key = String(inner[inner.startIndex..<space])
            var value = String(inner[inner.index(after: space)...])
            if value.hasPrefix("\""), value.hasSuffix("\""), value.count >= 2 {
                value = String(value.dropFirst().dropLast())
            }
            values[key] = value
        }
        return values
    }

    /// FIDE dates are dot-separated and may be partial ("2026.08.??").
    private static func gameDate(_ string: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for format in ["yyyy.MM.dd", "yyyy.MM", "yyyy"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: string) { return date }
        }
        return nil
    }
}