import Foundation
import ChessAnalyzerCore

/// Bridges the Hobbes engine (via the generated UniFFI Swift bindings) to the
/// engine-agnostic protocols in ChessAnalyzerCore.
///
/// Threading: the underlying `ChessEngine` is internally synchronised, but a
/// running `analyze` blocks for the whole search. Each concurrent flow should
/// therefore own its own bridge instance: the UI uses one, and every analysis
/// job creates a fresh one inside its detached task.
final class HobbesBridge {
    private let engine = ChessEngine()
}

// MARK: - MoveResolver (PGN replay and board interaction)

extension HobbesBridge: MoveResolver {
    func setFen(_ fen: String) throws {
        try engine.setFen(fen: fen)
    }

    func legalMoves() throws -> [ResolvedMove] {
        try engine.legalMovesDetailed().map { ResolvedMove(uci: $0.uci, san: $0.san) }
    }

    func makeMove(uci: String) throws {
        try engine.makeMove(uci: uci)
    }

    func currentFen() throws -> String {
        engine.getFen()
    }
}

// MARK: - PositionAnalyzer (analysis pipeline)

extension HobbesBridge: PositionAnalyzer {
    /// Evaluate a position and return the engine's best move plus the
    /// normalised score.
    func evaluate(fen: String, movetimeMs: UInt64) throws -> PositionEvaluation {
        try engine.setFen(fen: fen.isEmpty ? Fen.startpos : fen)
        let result = try engine.analyze(limits: SearchLimits(
            depth: 0,
            movetimeMs: movetimeMs,
            softNodes: 0,
            hardNodes: 0
        ))
        // Resolve the best move's SAN for explanations and display.
        let bestSan = result.bestMove.isEmpty
            ? nil
            : engine.legalMovesDetailed().first(where: { $0.uci == result.bestMove })?.san
        return PositionEvaluation(
            bestUci: result.bestMove,
            bestSan: bestSan,
            bestScoreCp: MateNormalizer.normalize(
                scoreCp: Int(result.score),
                mate: Int(result.mate)
            ),
            depth: Int(result.depth)
        )
    }
}

// MARK: - Game-level orchestration (run off the main actor)

struct ReplayOutcome {
    var moves: [(uci: String, san: String)]
    var fens: [String]
    var errorMessage: String?
}

/// Replay a game's PGN moves into UCI moves + the position list.
func replayGame(_ game: GameRecord) -> ReplayOutcome {
    let bridge = HobbesBridge()
    do {
        try bridge.setFen(game.startFen ?? Fen.startpos)
    } catch {
        return ReplayOutcome(moves: [], fens: [], errorMessage: "cannot load start position: \(error)")
    }
    let result = replaySAN(game.pgnMoves, resolver: bridge)
    guard result.succeeded else {
        return ReplayOutcome(
            moves: [], fens: [],
            errorMessage: "replay failed at ply \(result.failedAtPly ?? -1): \(result.errorMessage ?? "?")"
        )
    }
    let moves = zip(result.moves, game.pgnMoves).map { (uci: $0.0, san: $0.1) }
    return ReplayOutcome(moves: moves, fens: result.fens, errorMessage: nil)
}

/// Run the full analysis pipeline for a game off the main actor.
/// `onProgress` fires with (completedPositions, totalPositions).
func runGameAnalysis(
    _ game: GameRecord,
    movetimeMs: UInt64,
    onProgress: @escaping @Sendable (Int, Int) -> Void
) throws -> GameAnalysis {
    let replay = replayGame(game)
    guard replay.errorMessage == nil else {
        throw NSError(
            domain: "ChessAnalyzer", code: 1,
            userInfo: [NSLocalizedDescriptionKey: replay.errorMessage ?? "replay failed"]
        )
    }
    let bridge = HobbesBridge()
    let analyzedMoves = replay.moves.map { AnalyzedMove(uci: $0.uci, san: $0.san) }
    let engineVersion = "hobbes-\(ChessEngine().version())/\(movetimeMs)ms"
    return try analyzeGame(
        moves: analyzedMoves,
        fens: replay.fens,
        analyzer: bridge,
        movetimeMs: movetimeMs,
        engineInfo: engineVersion,
        onProgress: onProgress
    )
}