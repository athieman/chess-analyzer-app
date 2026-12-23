import Foundation

/// How a game ended, as text — the modal at the end of a review and the
/// basis for the end-of-game speech. Pure functions over the record so the
/// wording is unit-tested.
enum GameEnd {
    /// The winner's name, or nil for draws/unknown results.
    static func winner(_ game: GameRecord) -> String? {
        switch game.result {
        case .whiteWin: return game.white
        case .blackWin: return game.black
        case .draw, .unknown: return nil
        }
    }

    /// "<Player> wins by <reason>", "Stalemate", "Abandoned", or a draw
    /// description; nil when the record says nothing conclusive.
    static func message(_ game: GameRecord) -> String? {
        switch game.endReason {
        case "stalemate":
            return "Stalemate"
        case "aborted":
            return "Abandoned"
        case "agreed":
            return "Draw by agreement"
        case "repetition":
            return "Draw by repetition"
        case "insufficientMaterial":
            return "Draw — insufficient material"
        case "fiftyMoves":
            return "Draw by the 50-move rule"
        case "timeVsInsufficient":
            return "Draw — time vs insufficient material"
        case "bughousePartnerDraw":
            return "Draw — bughouse partner draw"
        case let reason?:
            guard let winner = winner(game) else { return nil }
            return "\(winner) wins by \(phrase(reason))"
        case nil:
            // Records stored before end reasons existed: still say who won.
            switch game.result {
            case .whiteWin: return "\(game.white) wins"
            case .blackWin: return "\(game.black) wins"
            case .draw: return "Draw"
            case .unknown: return nil
            }
        }
    }

    /// The reason as prose for "wins by …".
    static func phrase(_ reason: String) -> String {
        switch reason {
        case "checkmate": return "checkmate"
        case "resigned": return "resignation"
        case "timeout": return "timeout"
        case "abandoned": return "abandonment"
        case "cheat": return "the opponent cheating"
        case "kingOfTheHill": return "King of the Hill"
        case "threeCheck": return "three-check"
        default: return reason
        }
    }
}