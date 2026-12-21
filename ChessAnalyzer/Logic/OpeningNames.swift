import Foundation

/// Opening names from a game's opening moves, by longest-prefix match over
/// a compact table of the most common lines. Deliberately name-oriented
/// rather than ECO-exact: the repertoire and stats views want "Sicilian
/// Defense", not B20-classification precision, and a wrong-but-reasonable
/// family name beats a missing one. Unrecognized openings return nil and
/// the UI falls back to showing the moves.
enum OpeningNames {
    /// SAN prefix -> opening name. Prefixes are normalized (lowercase, no
    /// check/mate marks) and space-separated.
    private static let table: [String: String] = [
        // 1.e4 e5 family
        "e4 e5": "Open Game",
        "e4 e5 Nf3 Nc6 Bb5": "Ruy López",
        "e4 e5 Nf3 Nc6 Bc4": "Italian Game",
        "e4 e5 Nf3 Nc6 d4": "Scotch Game",
        "e4 e5 Nf3 Nc6 Nc3": "Three Knights",
        "e4 e5 Nf3 Nf6": "Petrov's Defense",
        "e4 e5 Nc3": "Vienna Game",
        "e4 e5 f4": "King's Gambit",
        "e4 e5 Bc4": "Bishop's Opening",
        "e4 e5 d4": "Center Game",
        // 1.e4 other replies
        "e4 c5": "Sicilian Defense",
        "e4 e6": "French Defense",
        "e4 c6": "Caro-Kann Defense",
        "e4 d5": "Scandinavian Defense",
        "e4 d6": "Pirc Defense",
        "e4 Nf6": "Alekhine's Defense",
        "e4 g6": "Modern Defense",
        "e4 Nc6": "Nimzowitsch Defense",
        "e4 b6": "Owen's Defense",
        // 1.d4 family
        "d4 d5": "Closed Game",
        "d4 d5 c4": "Queen's Gambit",
        "d4 d5 c4 e6": "Queen's Gambit Declined",
        "d4 d5 c4 c6": "Slav Defense",
        "d4 d5 c4 dxc4": "Queen's Gambit Accepted",
        "d4 d5 Nf3": "Closed Game",
        "d4 d5 Bf4": "London System",
        "d4 d5 Bg5": "London System",
        "d4 Nf6": "Indian Defense",
        "d4 Nf6 c4 e6": "Indian Defense",
        "d4 Nf6 c4 e6 Nf3 b6": "Queen's Indian Defense",
        "d4 Nf6 c4 e6 Nf3 d5": "Queen's Indian Defense",
        "d4 Nf6 c4 g6": "Grünfeld Defense",
        "d4 Nf6 c4 c5": "Benoni Defense",
        "d4 Nf6 c4 e6 g3": "Catalan Opening",
        "d4 f5": "Dutch Defense",
        "d4 e6": "Réti-family",
        // Flank openers
        "c4": "English Opening",
        "Nf3": "Réti Opening",
        "b3": "Nimzo-Larsen Attack",
        "f4": "Bird's Opening",
        "g3": "King's Fianchetto Opening",
    ]

    /// The opening name for a game's moves, if the opening is recognized.
    /// Matches the longest known prefix (up to 8 plies), so deeper, more
    /// specific names win over generic families.
    static func name(forMoves moves: [String]) -> String? {
        let normalized = moves.prefix(8).map(normalize)
        var best: String?
        var bestLength = 0
        for (prefix, name) in table {
            let tokens = prefix.split(separator: " ")
            guard tokens.count <= normalized.count, tokens.count > bestLength else { continue }
            var matches = true
            for (i, token) in tokens.enumerated() {
                // Table keys keep readable case ("Nf3"); compared moves are
                // lowercased, so compare case-insensitively.
                if normalized[i] != token.lowercased() { matches = false; break }
            }
            if matches {
                best = name
                bestLength = tokens.count
            }
        }
        return best
    }

    /// A short grouping key for the first `plies` moves (default 2 full
    /// moves): the moves themselves, normalized. Two games group together
    /// when they share the opening's first moves, even when names differ.
    static func familyKey(forMoves moves: [String], plies: Int = 4) -> String {
        moves.prefix(plies).map(normalize).joined(separator: " ")
    }

    /// Move text for display: "1.e4 c5 2.Nf3" — move numbers included.
    static func displayText(forMoves moves: [String], plies: Int = 4) -> String {
        var parts: [String] = []
        for i in 0..<min(plies, moves.count) {
            if i % 2 == 0 {
                parts.append("\(i / 2 + 1).\(moves[i])")
            } else {
                parts.append(moves[i])
            }
        }
        return parts.joined(separator: " ")
    }

    /// Lowercase SAN with check/mate marks and annotations stripped.
    private static func normalize(_ san: String) -> String {
        var s = san.lowercased()
        for mark in ["+", "#", "!", "?"] { s.removeAll { $0 == Character(mark) } }
        return s
    }
}
