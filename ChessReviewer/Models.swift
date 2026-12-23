import Foundation

/// Supported game sources. Both expose public, no-auth APIs keyed by username.
enum Platform: String, Codable, Sendable, CaseIterable, Identifiable {
    // Declaration order drives UI ordering (chess.com shows first/left).
    case chesscom
    case lichess
    /// Games imported from PGN files. Not selectable when adding an account
    /// (there is no account) and never synced; the import flow creates it.
    case imported
    /// Games played against the built-in engine. Built on the fly for the
    /// post-game review; never an account, never synced, never downloaded.
    case play

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .lichess: return "Lichess"
        case .chesscom: return "Chess.com"
        case .imported: return "Imported"
        case .play: return "Game"
        }
    }
}

/// A user-added account to track.
struct PlayerProfile: Codable, Sendable, Identifiable, Equatable {
    var platform: Platform
    var username: String
    var displayName: String?
    var addedAt: Date
    var lastSyncAt: Date?
    var gameCount: Int
    /// Sync cursor for incremental fetches; updated on every ingest. Never
    /// use this for account-age decisions — see `joinedAt`.
    var syncCursor: String?
    /// When the account was created (from the platform API at add time).
    /// Download-all uses this to bound archive walks; it is never overwritten
    /// by syncing. Absent on profiles stored before this field existed
    /// (decodes to nil; downloads then walk the full history).
    var joinedAt: Date?

    var id: String { "\(platform.rawValue):\(username.lowercased())" }

    init(
        platform: Platform,
        username: String,
        displayName: String? = nil,
        addedAt: Date = Date(),
        lastSyncAt: Date? = nil,
        gameCount: Int = 0,
        syncCursor: String? = nil,
        joinedAt: Date? = nil
    ) {
        self.platform = platform
        self.username = username
        self.displayName = displayName
        self.addedAt = addedAt
        self.lastSyncAt = lastSyncAt
        self.gameCount = gameCount
        self.syncCursor = syncCursor
        self.joinedAt = joinedAt
    }
}

/// Normalized game outcome from White's perspective.
enum GameResult: String, Codable, Sendable, CaseIterable {
    case whiteWin = "w"
    case blackWin = "b"
    case draw = "d"
    /// Unknown / in progress / not applicable.
    case unknown = "*"

    var label: String {
        switch self {
        case .whiteWin: return "1-0"
        case .blackWin: return "0-1"
        case .draw: return "½-½"
        case .unknown: return "?"
        }
    }
}

/// One downloaded game. `pgnMoves` holds the main-line SAN moves (comments and
/// variations stripped); everything needed for display and replay.
struct GameRecord: Codable, Sendable, Identifiable, Equatable {
    /// Platform-native game id, unique per platform.
    var id: String
    var platform: Platform
    var url: String?
    var white: String
    var black: String
    var whiteRating: Int?
    var blackRating: Int?
    var result: GameResult
    /// Time control label, e.g. "180+2" (chess.com) or "10+0" / "3.0" (Lichess).
    var timeControl: String?
    var endTime: Date?
    /// Position the game starts from; nil means the standard start position.
    var startFen: String?
    /// Main-line moves in SAN, without +/# annotations (replay-ready).
    var pgnMoves: [String]
    /// Normalized end-of-game reason ("checkmate", "resigned", "timeout",
    /// "stalemate", "insufficientMaterial", ...). Absent on records stored
    /// before this field existed; they simply show no reason.
    var endReason: String?

    init(
        id: String,
        platform: Platform,
        url: String? = nil,
        white: String,
        black: String,
        whiteRating: Int? = nil,
        blackRating: Int? = nil,
        result: GameResult,
        timeControl: String? = nil,
        endTime: Date? = nil,
        startFen: String? = nil,
        pgnMoves: [String],
        endReason: String? = nil
    ) {
        self.id = id
        self.platform = platform
        self.url = url
        self.white = white
        self.black = black
        self.whiteRating = whiteRating
        self.blackRating = blackRating
        self.result = result
        self.timeControl = timeControl
        self.endTime = endTime
        self.startFen = startFen
        self.pgnMoves = pgnMoves
        self.endReason = endReason
    }

    /// Stable storage key component.
    var storageName: String { id }

    /// Color ("w"/"b") of the given username in this game, if present.
    func color(of username: String) -> String? {
        if white.lowercased() == username.lowercased() { return "w" }
        if black.lowercased() == username.lowercased() { return "b" }
        return nil
    }
}

/// Minimal FEN reader for board display and side-to-move detection.
enum Fen {
    static let startpos = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"

    /// Piece placement as a map from square (e.g. "e4") to piece character
    /// (uppercase = white). Returns nil for a malformed board section.
    static func placement(_ fen: String) -> [String: Character]? {
        let fields = fen.split(separator: " ", maxSplits: 1).map(String.init)
        guard let boardPart = fields.first else { return nil }
        var squares: [String: Character] = [:]
        var rank = 8
        var file = 0
        for c in boardPart {
            switch c {
            case "/":
                rank -= 1
                file = 0
                if rank < 1 { return nil }
            case "1"..."8":
                file += Int(String(c))!
                if file > 8 { return nil }
            default:
                guard file <= 8, rank >= 1 else { return nil }
                let fileChar = Character(UnicodeScalar(UInt8(97 + file)))
                squares["\(fileChar)\(rank)"] = c
                file += 1
            }
        }
        // After the eighth rank field the rank counter still reads 1 (only
        // '/' decrements it) and the file counter has reached 8.
        return rank == 1 && file == 8 ? squares : nil
    }

    /// "w" or "b": side to move. Defaults to white on malformed input.
    static func sideToMove(_ fen: String) -> String {
        fen.split(separator: " ").dropFirst().first.map(String.init) == "b" ? "b" : "w"
    }
}