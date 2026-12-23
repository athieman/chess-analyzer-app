import Foundation

/// PGN and CSV rendering of stored games, for share/export.
enum ExportBuilder {
    /// One game as PGN: standard headers plus the main line. Games without
    /// moves export with headers only (the record still identifies them).
    static func pgn(for game: GameRecord) -> String {
        var headers: [(String, String)] = [("Event", "Chess Reviewer")]
        if let url = game.url, !url.isEmpty { headers.append(("Site", url)) }
        if let end = game.endTime {
            let f = DateFormatter()
            f.dateFormat = "yyyy.MM.dd"
            f.timeZone = TimeZone(identifier: "UTC")
            headers.append(("Date", f.string(from: end)))
        }
        headers.append(("White", game.white))
        headers.append(("Black", game.black))
        if let r = game.whiteRating { headers.append(("WhiteElo", "\(r)")) }
        if let r = game.blackRating { headers.append(("BlackElo", "\(r)")) }
        if let tc = game.timeControl, !tc.isEmpty { headers.append(("TimeControl", tc)) }
        let result = pgnResult(game.result)
        headers.append(("Result", result))
        if let reason = game.endReason { headers.append(("Termination", terminationText(reason))) }

        let headerText = headers.map { "[\($0.0) \"\($0.1.replacingOccurrences(of: "\"", with: "'"))\"]" }
            .joined(separator: "\n")
        return headerText + "\n\n" + moveText(game.pgnMoves) + "\n\n\(result)\n"
    }

    /// Every game as PGN, separated by blank game boundaries.
    static func pgnCollection(for games: [GameRecord]) -> String {
        games.map { pgn(for: $0) }.joined(separator: "\n")
    }

    /// A spreadsheet-friendly CSV: one row per game with the player's
    /// perspective columns first.
    static func csv(for games: [GameRecord], username: String) -> String {
        var rows = [
            "Date,White,Black,Result,MyColor,MyRating,OpponentRating,TimeControl,Termination,Opening,URL",
        ]
        let formatter: DateFormatter = {
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd"
            f.timeZone = TimeZone(identifier: "UTC")
            return f
        }()
        for game in games {
            let color = GameResults.color(game, username: username) ?? ""
            let myRating = GameResults.rating(game, username: username)
            let oppRating: Int? = color == "w" ? game.blackRating : (color == "b" ? game.whiteRating : nil)
            let resultText: String
            switch game.result {
            case .whiteWin: resultText = color == "w" ? "win" : (color == "b" ? "loss" : "white")
            case .blackWin: resultText = color == "b" ? "win" : (color == "w" ? "loss" : "black")
            case .draw, .unknown: resultText = "draw"
            }
            let opening = OpeningNames.name(forMoves: game.pgnMoves)
                ?? OpeningNames.displayText(forMoves: game.pgnMoves)
            rows.append([
                game.endTime.map { formatter.string(from: $0) } ?? "",
                game.white, game.black, resultText,
                color == "w" ? "white" : (color == "b" ? "black" : ""),
                myRating.map { String($0) } ?? "",
                oppRating.map { String($0) } ?? "",
                game.timeControl ?? "",
                game.endReason.map { terminationText($0) } ?? "",
                opening,
                game.url ?? "",
            ].map(csvField).joined(separator: ","))
        }
        return rows.joined(separator: "\n") + "\n"
    }

    // MARK: - Helpers

    static func pgnResult(_ result: GameResult) -> String {
        switch result {
        case .whiteWin: return "1-0"
        case .blackWin: return "0-1"
        case .draw, .unknown: return "1/2-1/2"
        }
    }

    static func terminationText(_ reason: String) -> String {
        switch reason {
        case "checkmate": return "Checkmate"
        case "resigned": return "Resignation"
        case "timeout": return "Time forfeit"
        case "abandoned": return "Abandonment"
        case "stalemate": return "Stalemate"
        case "agreement": return "Agreement"
        case "repetition": return "Repetition"
        case "insufficientMaterial": return "Insufficient material"
        case "fiftyMoves": return "50-move rule"
        case "timeVsInsufficient": return "Time vs insufficient material"
        case "bughousePartnerDraw": return "Bughouse partner draw"
        case "kingOfTheHill": return "King of the Hill"
        case "threeCheck": return "Three-check"
        case "aborted": return "Aborted"
        case "cheat": return "Cheating"
        default: return reason
        }
    }

    /// SAN tokens grouped into numbered moves, wrapped every four moves.
    private static func moveText(_ moves: [String]) -> String {
        var tokens: [String] = []
        for (i, move) in moves.enumerated() {
            if i % 2 == 0 { tokens.append("\(i / 2 + 1).") }
            tokens.append(move)
        }
        var lines: [String] = []
        var current: [String] = []
        for token in tokens {
            current.append(token)
            if current.count == 8 { // four moves
                lines.append(current.joined(separator: " "))
                current = []
            }
        }
        if !current.isEmpty { lines.append(current.joined(separator: " ")) }
        return lines.joined(separator: "\n")
    }

    private static func csvField(_ value: String) -> String {
        if value.contains(",") || value.contains("\"") || value.contains("\n") {
            return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return value
    }
}
