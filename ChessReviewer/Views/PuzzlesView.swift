import SwiftUI

/// Practice from the player's own games: every mistake and blunder the
/// engine found in their analyzed games, with the engine's best move as
/// the answer. Unpracticed puzzles come first; solving one schedules it
/// again after a week.
struct PuzzlesView: View {
    @EnvironmentObject private var model: AppModel
    let profile: PlayerProfile

    @State private var building = false
    @State private var session: [PuzzleRecord] = []
    @State private var showSession = false

    /// The account's puzzles, cached: with ~40k records a filter over the
    /// whole bank on every render (every scroll tick re-reads `body`) is
    /// the difference between smooth and hung. Populated outside `body`
    /// (never mutate @State during view update — that invalidates and
    /// re-renders in a loop) by `refreshCaches`, on load and on changes.
    @State private var cachedMyPuzzles: [PuzzleRecord] = []

    /// Practice queue: never solved or stale (7+ days) first, oldest need
    /// first; the rest (recently solved) after them. Cached alongside
    /// `cachedMyPuzzles` — recomputing two filters + a sort + a shuffle
    /// over 40k records on every render is what made scrolling hang.
    @State private var cachedQueue: [PuzzleRecord] = []

    private var myPuzzles: [PuzzleRecord] { cachedMyPuzzles }
    private var practiceQueue: [PuzzleRecord] { cachedQueue }

    /// (Re)build both caches. Called from `.task` and `.onChange` — never
    /// from inside `body`, because mutating @State during a view update
    /// invalidates the render and can loop.
    private func refreshCaches() {
        let puzzles = model.puzzleBank.filter { $0.profileId == profile.id }
        cachedMyPuzzles = puzzles
        let week: Double = 7 * 24 * 60 * 60
        let now = Date().timeIntervalSince1970
        func lastTouched(_ p: PuzzleRecord) -> Double {
            p.lastSolvedAt.map { $0.timeIntervalSince1970 } ?? 0
        }
        let due = puzzles.filter { now - lastTouched($0) > week }
        let fresh = puzzles.filter { now - lastTouched($0) <= week }
        cachedQueue = due.sorted { lastTouched($0) < lastTouched($1) } + fresh.shuffled()
    }

    var body: some View {
        List {
            Section {
                if building {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Finding your mistakes…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Button {
                        startSession()
                    } label: {
                        Label("Practice (\(practiceQueue.count))", systemImage: "figure.wave")
                    }
                    .disabled(practiceQueue.isEmpty)
                    Button("Rebuild from Analyzed Games") {
                        building = true
                        Task {
                            await model.rebuildPuzzleBank(for: profile)
                            building = false
                        }
                    }
                    .disabled(building || !model.areGamesLoaded(profile))
                }
            } footer: {
                Text("Puzzles come from games you've analyzed — analyze more games for more puzzles.")
            }

            Section("From Your Games") {
                if myPuzzles.isEmpty && !building {
                    Text("No puzzles yet. Analyze a few games first.")
                        .foregroundStyle(.secondary)
                }
                // The full bank, newest first — no display cap. List is
                // lazy, so thousands of rows cost nothing until scrolled.
                // Tapping a row plays that puzzle first, then continues
                // through the rest of the queue (the rows used to be inert:
                // only the Practice button did anything).
                ForEach(myPuzzles) { puzzle in
                    Button {
                        startSession(startingFrom: puzzle)
                    } label: {
                        PuzzleRow(puzzle: puzzle)
                    }
                    .contentShape(Rectangle())
                }
            }
        }
        .navigationTitle("Puzzles")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: profile.id) {
            await model.loadPuzzleBank()
            refreshCaches()
        }
        // Keep the caches in step with the bank (rebuilds, solves,
        // profile switches): any change re-filters once, not per render.
        .onChange(of: model.puzzleBank.count) { _ in refreshCaches() }
        .onChange(of: profile.id) { _ in refreshCaches() }
        .navigationDestination(isPresented: $showSession) {
            PuzzlePlayView(puzzles: session, profile: profile)
        }
    }

    private func startSession() {
        // The whole queue, shuffled — as many puzzles as the user wants.
        // Recently solved ones sit at the back, so the run still leads with
        // the weakest positions.
        session = practiceQueue.shuffled()
        showSession = !session.isEmpty
    }

    /// Start a session beginning with `puzzle` — what tapping a row in
    /// "From Your Games" does — then continue through the rest of the
    /// queue so "Next" keeps the run going.
    private func startSession(startingFrom puzzle: PuzzleRecord) {
        session = [puzzle] + practiceQueue.shuffled().filter { $0.id != puzzle.id }
        showSession = true
    }
}

private struct PuzzleRow: View {
    let puzzle: PuzzleRecord

    /// Precomputed once per row instance: splitting the id on every render
    /// of 40k rows allocates on every scroll tick.
    private let moveLabel: String

    init(puzzle: PuzzleRecord) {
        self.puzzle = puzzle
        self.moveLabel = "Move \(puzzle.id.split(separator: "#").last ?? "") · you played \(puzzle.playedSan)"
    }

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                // Explicit colour: the row is a Button, whose default style
                // would tint the label with the accent colour.
                Text("vs \(puzzle.opponent)")
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                Text(moveLabel)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(puzzle.classification == "blunder" ? "Blunder" : "Mistake")
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(
                    (puzzle.classification == "blunder" ? Color.red : Color.orange).opacity(0.15),
                    in: Capsule())
                .foregroundStyle(puzzle.classification == "blunder" ? .red : .orange)
            if puzzle.solvedCount > 0 {
                Text("×\(puzzle.solvedCount)")
                    .font(.caption2)
                    .foregroundStyle(Theme.accent)
            }
        }
    }
}

/// The practice session: one puzzle at a time, board from the player's own
/// side, judged against the engine's recorded best move.
struct PuzzlePlayView: View {
    let puzzles: [PuzzleRecord]
    let profile: PlayerProfile

    @EnvironmentObject private var model: AppModel
    @State private var index = 0
    /// Board interaction mirrors the review screen: tap-select or drag.
    // LazyChessEngine, not a bare ChessEngine(): this default expression
    // re-runs on every re-initialization of the view struct, and on iOS
    // each engine creation copies a ~109 MB NNUE replica (shared memory is
    // sandbox-denied on device). See EnginePool.
    @State private var engine = LazyChessEngine()
    @State private var selectedSquare: String? = nil
    @State private var legalTargets: [String] = []
    @State private var outcome: Outcome? = nil
    /// Why the player's last attempted move was illegal (shown in place of
    /// the "Your move" caption and spoken); nil once they select again.
    @State private var illegalMoveMessage: String? = nil

    /// The reveal sequence: a puzzle opens on the position BEFORE the
    /// opponent's preceding move, waits 300 ms, slides that move in, then
    /// hands the board over with the move's squares highlighted. Puzzles
    /// without the predecessor on record skip straight to ready.
    private enum RevealPhase: Equatable { case setup, sliding, ready }
    @State private var revealPhase: RevealPhase = .ready

    private enum Outcome: Equatable {
        case solved
        case missed(bestUci: String, bestSan: String)
    }

    private var puzzle: PuzzleRecord? {
        guard index >= 0, index < puzzles.count else { return nil }
        return puzzles[index]
    }

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if let puzzle {
                VStack(spacing: 12) {
                    Text("Puzzle \(index + 1) of \(puzzles.count) — find the best move")
                        .font(.subheadline.weight(.medium))

                    // Captured-material strips, like the review screen's —
                    // derived from the position itself, since a puzzle
                    // carries no move history. Each side's strip shows the
                    // pieces THAT side has captured, above the board for the
                    // side on top.
                    captureStrip(color: puzzle.color == "b" ? "w" : "b")

                    BoardView(
                        fen: boardFen(puzzle),
                        flipped: puzzle.color == "b",
                        lastMove: revealPhase == .ready ? lastMoveSquares(puzzle) : nil,
                        selectedSquare: selectedSquare,
                        legalTargets: legalTargets,
                        arrow: outcome == .solved ? nil : bestMoveArrow(puzzle),
                        interactive: outcome == nil && revealPhase == .ready,
                        onSquareTap: handleTap,
                        onSquareDrag: handleDrag,
                        slidingPiece: revealPhase == .sliding
                            ? slideInfo(puzzle) : nil)
                        .aspectRatio(1, contentMode: .fit)

                    captureStrip(color: puzzle.color == "b" ? "b" : "w")

                    outcomePanel(puzzle)

                    if outcome == nil, revealPhase == .ready {
                        if let reason = illegalMoveMessage {
                            Text(reason)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.red)
                                .multilineTextAlignment(.center)
                        } else {
                            Text("Your move as \(puzzle.color == "w" ? "White" : "Black").")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } else {
                VStack(spacing: 12) {
                    Text("🎉").font(.largeTitle)
                    Text("Session complete!")
                        .font(.headline)
                    Button("Done") { dismiss() }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding()
        .navigationTitle("Practice")
        .navigationBarTitleDisplayMode(.inline)
        // Per puzzle (the session view persists across puzzles): reset the
        // board and run the reveal sequence.
        .task(id: puzzle?.id) {
            prepareBoard()
            await runReveal()
        }
    }

    // MARK: Interaction

    private func prepareBoard() {
        guard let puzzle else { return }
        // A new puzzle is a new position: never keep narrating the previous
        // one's verdict. Covers every entry point (Next, tapping a row,
        // restarting the queue) because this runs from the per-puzzle task.
        SpeechManager.shared.stop()
        try? engine.borrowing().setFen(fen: puzzle.fen)
        selectedSquare = nil
        legalTargets = []
        outcome = nil
    }

    /// The reveal timeline: hold the pre-move position 300 ms, slide the
    /// opponent's move in, then hand over the board. Cancelled automatically
    /// when the puzzle changes.
    private func runReveal() async {
        guard let puzzle, puzzle.setupFen != nil,
              let last = puzzle.lastMove, last.count >= 4 else {
            revealPhase = .ready
            return
        }
        revealPhase = .setup
        try? await Task.sleep(nanoseconds: 300_000_000)
        guard !Task.isCancelled else { return }
        revealPhase = .sliding
        try? await Task.sleep(nanoseconds: 450_000_000)
        guard !Task.isCancelled else { return }
        revealPhase = .ready
        // The slide is the opponent's move landing: sound it like the
        // review board does — a capture when the destination square was
        // occupied before the move (en passant reads as a quiet move;
        // an acceptable edge).
        if last.count >= 4 {
            let destination = String(last.dropFirst(2).prefix(2))
            let wasOccupied = Fen.placement(puzzle.setupFen ?? "").map { $0[destination] != nil } ?? false
            // The revealed move is the opponent's, and the puzzle position
            // is the board it lands on: if the side to move there is in
            // check, the move delivered it, and the check tone announces it.
            if IllegalMoveExplanation.isKingInCheck(fen: puzzle.fen) {
                SoundManager.shared.play(.check)
            } else {
                SoundManager.shared.play(wasOccupied ? .capture : .move)
            }
        }
    }

    /// The position the board shows during the reveal: the predecessor when
    /// one exists and the move has not landed yet, otherwise the puzzle
    /// position itself.
    private func boardFen(_ puzzle: PuzzleRecord) -> String {
        if revealPhase != .ready,
           let setup = puzzle.setupFen,
           let last = puzzle.lastMove, last.count >= 4 {
            return setup
        }
        return puzzle.fen
    }

    /// The opponent's preceding move as from/to squares, for the post-reveal
    /// highlight.
    private func lastMoveSquares(_ puzzle: PuzzleRecord) -> (from: String, to: String)? {
        guard let last = puzzle.lastMove, last.count >= 4 else { return nil }
        return (String(last.prefix(2)), String(last.dropFirst(2).prefix(2)))
    }

    /// The piece that slides during the reveal: whatever stands on the move's
    /// origin square in the pre-move position.
    private func slideInfo(_ puzzle: PuzzleRecord) -> (character: Character, from: String, to: String)? {
        guard revealPhase == .sliding,
              let setup = puzzle.setupFen,
              let last = puzzle.lastMove, last.count >= 4,
              let squares = lastMoveSquares(puzzle),
              let character = Fen.placement(setup)?[squares.from] else { return nil }
        return (character, squares.from, squares.to)
    }

    private func bestMoveArrow(_ puzzle: PuzzleRecord) -> (from: String, to: String)? {
        guard let outcome, case .missed(let bestUci, _) = outcome, bestUci.count >= 4 else { return nil }
        return (String(bestUci.prefix(2)), String(bestUci.dropFirst(2).prefix(2)))
    }

    private func handleTap(_ square: String) {
        guard outcome == nil, let puzzle else { return }
        if selectedSquare == nil {
            illegalMoveMessage = nil
            try? engine.borrowing().setFen(fen: puzzle.fen)
            let moves = engine.borrowing().legalMovesDetailed().filter { $0.uci.hasPrefix(square) }
            guard !moves.isEmpty else { return }
            selectedSquare = square
            legalTargets = moves.map { String($0.uci.dropFirst(2)) }
            return
        }
        attemptMove(from: selectedSquare!, to: square, puzzle: puzzle)
    }

    private func handleDrag(_ from: String, _ to: String) {
        guard outcome == nil, let puzzle else { return }
        attemptMove(from: from, to: to, puzzle: puzzle)
    }

    /// One side's captured pieces + "+N" chip, from the displayed position
    /// (which tracks the reveal: setup fen mid-slide, puzzle fen after).
    private func captureStrip(color: String) -> some View {
        let info = puzzle.map { CaptureSummarizer.fromPosition(fen: boardFen($0)) }
            ?? CaptureInfo()
        // Centered over the board's width: on iPad the session column is
        // much wider than the board, and edge-aligned Spacers pushed the
        // strips to the far corners instead of keeping them with the board.
        return HStack {
            Spacer(minLength: 0)
            if color == "w" {
                CaptureChips(pieces: info.byWhite, ahead: max(0, info.materialDiff))
            } else {
                CaptureChips(pieces: info.byBlack, ahead: max(0, -info.materialDiff))
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
    }

    private func attemptMove(from: String, to: String, puzzle: PuzzleRecord) {
        selectedSquare = nil
        legalTargets = []
        try? engine.borrowing().setFen(fen: puzzle.fen)
        let legal = engine.borrowing().legalMovesDetailed()
        let prefix = from + to
        guard let chosen = legal.first(where: { $0.uci.hasPrefix(prefix) }) else {
            // A tap that no piece of this kind could ever reach is a
            // mis-tap, not an attempted move: deselect quietly. Only the
            // pseudo-legal-but-forbidden moves (check, pin, castling,
            // own piece) are worth explaining — otherwise every stray tap
            // earns a lecture about rules the player never meant to break.
            switch IllegalMoveExplanation.classify(
                fen: puzzle.fen, moverColor: puzzle.color,
                from: from, to: to, legalUCIs: legal.map(\.uci)) {
            case .legal, .geometry:
                return
            case .rule(let reason):
                illegalMoveMessage = reason
                SpeechManager.shared.speak(reason)
                return
            }
        }
        illegalMoveMessage = nil
        // A promotion answer counts when the piece matches the recorded
        // best; otherwise any promotion to the square is accepted.
        let bestIsPromotion = puzzle.bestUci.count > 4
        let matches: Bool
        if bestIsPromotion {
            matches = chosen.uci == puzzle.bestUci
                || (chosen.uci.count == 4 && chosen.uci.prefix(4) == puzzle.bestUci.prefix(4))
        } else {
            matches = chosen.uci.prefix(4) == puzzle.bestUci.prefix(4)
        }
        if matches {
            outcome = .solved
            model.markPuzzleSolved(puzzle)
            // Spoken feedback (silent when no voice is selected): a varied
            // congratulation, then why the move is the best one.
            var spoken = SpeechPhrases.randomCongratulation()
            if let why = spokenExplanation(puzzle) {
                spoken += " " + why
            }
            SpeechManager.shared.speak(spoken)
        } else {
            outcome = .missed(bestUci: puzzle.bestUci, bestSan: puzzle.bestSan)
            // The arrow showing the best move is visual only, so the voice
            // names it — with a varied "not quite" opener, then why the best
            // move beats the one played.
            var spoken = SpeechPhrases.randomNotQuite()
                + " You played \(SpeechText.spokenForm(of: chosen.san))."
                + " The best move was \(SpeechText.spokenForm(of: puzzle.bestSan))."
            if let why = spokenExplanation(puzzle) {
                spoken += " " + why
            }
            SpeechManager.shared.speak(spoken)
        }
    }

    /// The puzzle's explanation in speakable form: SAN tokens rendered as
    /// letters and captures, the same conversion the review screen uses.
    private func spokenExplanation(_ puzzle: PuzzleRecord) -> String? {
        guard let explanation = puzzle.explanation,
              !explanation.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return SpeechText.convertingSAN(in: explanation)
    }

    @ViewBuilder
    private func outcomePanel(_ puzzle: PuzzleRecord) -> some View {
        switch outcome {
        case .solved:
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Text("🎯").font(.title2)
                    Text("Great find — \(puzzle.bestSan) is best!")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.green)
                    Spacer()
                    Button("Next") { advance() }
                        .buttonStyle(.borderedProminent)
                }
                if let explanation = puzzle.explanation, !explanation.isEmpty {
                    Text(explanation)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        case .missed:
            // The blue arrow on the board shows the best move; this caption
            // and the voice say why it beats the move played.
            VStack(spacing: 8) {
                if let explanation = puzzle.explanation, !explanation.isEmpty {
                    Text(explanation)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Button("Next") { advance() }
                    .buttonStyle(.borderedProminent)
            }
        case nil:
            EmptyView()
        }
    }

    private func advance() {
        index += 1
        illegalMoveMessage = nil
        prepareBoard()
    }
}
