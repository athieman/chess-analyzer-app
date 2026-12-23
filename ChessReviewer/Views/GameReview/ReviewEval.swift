import Foundation

/// The review screen's evaluation-bar inputs, as pure functions.
///
/// The records carry mover-relative centipawns, so the views flip the sign
/// into White's frame; these functions own that arithmetic (and the mate
/// scale) so it is unit-testable instead of tangled in view state.
enum ReviewEval {
    /// The evaluation of the position on the board, from White's
    /// perspective: the played move's resulting position during playback,
    /// or the pre-move position while a training pause is up.
    ///
    /// - `lineEvalScore` / `lineFen`: an explored step's own engine result
    ///   (raw search score, from the position's side-to-move frame) and its
    ///   FEN. Takes precedence when present.
    /// - `paused`: a training pause is showing the PRE-move position, so
    ///   the paused ply's assessment contributes its BEFORE evaluation.
    /// - `trainingAssessment`: the paused ply's assessment (nil-aware: a
    ///   training pause without an assessment reads 0, matching the view's
    ///   original guard).
    /// - `assessment`: the current main-line ply's assessment (playback).
    static func evalCp(
        lineEvalScore: Int32?,
        lineFen: String?,
        paused: Bool,
        trainingAssessment: MoveAssessment?,
        assessment: MoveAssessment?
    ) -> Int {
        if let score = lineEvalScore, let fen = lineFen {
            // The search score is from the position's side-to-move
            // perspective; flip it to White's frame for the bar.
            return sideToMove(fen) == "w" ? Int(score) : -Int(score)
        }
        let chosen = paused ? trainingAssessment : assessment
        guard let a = chosen else { return 0 }
        let cp = paused ? a.evalBeforeCp : a.evalAfterCp
        return a.color == "w" ? Int(cp) : -Int(cp)
    }

    /// Moves until mate for the position on screen, for the bar's "M3"
    /// label: explored positions carry the engine's mate distance directly;
    /// game-line assessments carry it inside the normalized ±9000+ scale.
    ///
    /// - `lineMode`: an explored step is on screen. Its mate distance is
    ///   the only source then — a step still searching (nil/0) reports no
    ///   mate rather than falling back to the main line's assessment.
    static func mateIn(
        lineMode: Bool,
        lineEvalMate: Int32?,
        paused: Bool,
        assessment: MoveAssessment?
    ) -> Int? {
        if lineMode {
            guard let mate = lineEvalMate, mate != 0 else { return nil }
            return Int(abs(mate))
        }
        guard !paused, let a = assessment else { return nil }
        let cp = Int(a.evalAfterCp)
        guard abs(cp) >= 9000 else { return nil }
        let mate = abs(cp) - 9000
        // 0 means "mated in 0" — the position on screen is already
        // checkmate; there is no count to show and the bar renders a
        // plain "M" for that.
        return mate > 0 ? mate : nil
    }

    /// Maps the evaluation to the bar's white share with a logistic curve;
    /// mate-scale values saturate the bar at either end.
    static func whiteShare(centipawns: Int) -> Double {
        1.0 / (1.0 + exp(-Double(centipawns) / 300.0))
    }

    /// The FEN's side to move ("w"/"b"); defaults to "w" when unreadable.
    static func sideToMove(_ fen: String) -> String {
        fen.split(separator: " ").dropFirst().first.map(String.init) ?? "w"
    }
}