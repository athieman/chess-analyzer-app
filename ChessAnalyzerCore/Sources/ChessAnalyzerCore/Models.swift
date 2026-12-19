import Foundation

/// Supported game sources. Both expose public, no-auth APIs keyed by username.
public enum Platform: String, Codable, Sendable, CaseIterable, Identifiable {
    case lichess
    case chesscom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .lichess: return "Lichess"
        case .chesscom: return "Chess.com"
        }
    }
}

/// A user-added account to track.
public struct PlayerProfile: Codable, Sendable, Identifiable, Equatable {
    public var platform: Platform
    public var username: String
    public var displayName: String?
    public var addedAt: Date
    public var lastSyncAt: Date?
    public var gameCount: Int
    /// Platform-native cursor for incremental sync (Lichess: last game timestamp;
    /// chess.com: last archive month URL fetched).
    public var syncCursor: String?

    public var id: String { "\(platform.rawValue):\(username.lowercased())" }

    public init(
        platform: Platform,
        username: String,
        displayName: String? = nil,
        addedAt: Date = Date(),
        lastSyncAt: Date? = nil,
        gameCount: Int = 0,
        syncCursor: String? = nil
    ) {
        self.platform = platform
        self.username = username
        self.displayName = displayName
        self.addedAt = addedAt
        self.lastSyncAt = lastSyncAt
        self.gameCount = gameCount
        self.syncCursor = syncCursor
    }
}

/// Normalized game outcome from White's perspective.
public enum GameResult: String, Codable, Sendable, CaseIterable {
    case whiteWin = "w"
    case blackWin = "b"
    case draw = "d"
    /// Unknown / in progress / not applicable.
    case unknown = "*"

    public var label: String {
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
public struct GameRecord: Codable, Sendable, Identifiable, Equatable {
    /// Platform-native game id, unique per platform.
    public var id: String
    public var platform: Platform
    public var url: String?
    public var white: String
    public var black: String
    public var whiteRating: Int?
    public var blackRating: Int?
    public var result: GameResult
    /// Time control label, e.g. "180+2" (chess.com) or "10+0" / "3.0" (Lichess).
    public var timeControl: String?
    public var endTime: Date?
    /// Position the game starts from; nil means the standard start position.
    public var startFen: String?
    /// Main-line moves in SAN, without +/# annotations (replay-ready).
    public var pgnMoves: [String]

    public init(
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
        pgnMoves: [String]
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
    }

    /// Stable storage key component.
    public var storageName: String { id }

    /// Color ("w"/"b") of the given username in this game, if present.
    public func color(of username: String) -> String? {
        if white.lowercased() == username.lowercased() { return "w" }
        if black.lowercased() == username.lowercased() { return "b" }
        return nil
    }
}