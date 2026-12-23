import SwiftUI

/// Play a game against the Stockfish engine. Strength presets trade thinking
/// time, search depth, and occasional deliberately random moves for beatable
/// play; the clock is optional with three presets.
struct PlayView: View {
    @EnvironmentObject private var model: AppModel

    /// Opponent strength: thinking-time and depth tiers (the weak levels
    /// blunder through shallow calculation) plus a per-move chance of a
    /// random legal move — the human-weakness knob the tiers share.
    private enum Strength: String, CaseIterable, Identifiable {
        case casual = "Casual"
        case club = "Club"
        case strong = "Strong"
        var id: String { rawValue }

        var movetimeMs: UInt64 {
            switch self {
            case .casual: return 50
            case .club: return 500
            case .strong: return 5000
            }
        }

        /// Maximum search depth in plies (nil = unlimited). Capping depth
        /// — not just time — is what makes the weak tiers genuinely weak:
        /// 3 plies sees captures but misses two-move combinations, 6 plies
        /// sees simple tactics but blunders positional plans. Strong searches
        /// as deep as its 5-second budget allows.
        var maxDepth: UInt32? {
            switch self {
            case .casual: return 2
            case .club: return 6
            case .strong: return nil
            }
        }

        /// Per-move chance of playing a uniformly random legal move instead
        /// of the search's choice. Casual plays a third of its moves
        /// blindly, Club almost never, Strong never.
        var randomMoveChance: Double {
            switch self {
            case .casual: return 0.33
            case .club: return 0.05
            case .strong: return 0.0
            }
        }
    }

    /// Clock choices: main time (nil = no clock) crossed with increment,
    /// so the setup offers the full combination matrix from two pickers
    /// instead of a long preset list.
    private let clockMainTimes: [(label: String, seconds: Double?)] = [
        ("No clock", nil),
        ("1 min", 60),
        ("2 min", 120),
        ("5 min", 300),
        ("10 min", 600),
    ]
    private let clockIncrements: [(label: String, seconds: Double)] = [
        ("+0 s", 0),
        ("+1 s", 1),
        ("+2 s", 2),
        ("+5 s", 5),
        ("+10 s", 10),
    ]

    // Position tracking: one engine holds the game so far; searches run on
    // a separate engine so the UI never blocks.
    // LazyChessEngine (not a bare ChessEngine()): this default expression
    // re-runs on every re-initialization of the view struct, and on iOS
    // each engine creation copies a ~109 MB NNUE replica (the shared-memory
    // path is sandbox-denied on device).
    @State private var engine = LazyChessEngine()
    /// The search engine is built once and reused: constructing a Stockfish
    /// engine costs 100 ms+ (network load, transposition-table allocation),
    /// dwarfing the weak tiers' thinking budgets — per-move construction was
    /// most of why replies felt slower than their limits.
    @State private var searchEngineHolder = SearchEngineHolder()
    @State private var historyFens: [String] = [Fen.startpos]
    @State private var playerColor = "w"
    @State private var strength: Strength = .club
    @State private var clockMainSeconds: Double? = 300
    @State private var clockIncrementSeconds: Double = 0
    @State private var timeLeft: [String: Double] = ["w": 300, "b": 300]
    @State private var thinking = false
    @State private var engineTask: Task<Void, Never>? = nil
    @State private var outcome: GameOutcome? = nil
    @State private var showSetup = true
    @State private var selectedSquare: String? = nil
    @State private var legalTargets: [String] = []
    /// Promotion awaiting a piece choice (queen, rook, bishop, knight all
    /// share the four-square prefix).
    @State private var pendingPromotion: [EngineMove] = []
    /// UCI moves played so far, parallel to `historyFens` (move i leads to
    /// historyFens[i+1]) — the last entry drives the board's move highlight.
    @State private var moves: [String] = []
    /// The same moves in SAN, for the post-game review (the review replays
    /// SAN through the engine).
    @State private var sanMoves: [String] = []
    /// How the current game ended ("checkmate", "resigned", "timeout",
    /// "stalemate") — the review's end dialog and crown read it. The engine
    /// outcome alone cannot distinguish them.
    @State private var endReason: String?
    /// Stable id for the played game's analyses, reset per game.
    @State private var gameId = UUID().uuidString

    private var fen: String { historyFens.last ?? Fen.startpos }
    private var sideToMove: String { Fen.sideToMove(fen) }
    private var playerTurn: Bool { sideToMove == playerColor && outcome == nil && !thinking }

    private var lastMove: (from: String, to: String)? {
        guard let uci = moves.last, uci.count >= 4 else { return nil }
        return (String(uci.prefix(2)), String(uci.dropFirst(2).prefix(2)))
    }

    /// Captures and material balance at the current position, from the same
    /// walking logic the review uses (UCI moves + the FEN before each).
    private var captureInfo: CaptureInfo {
        CaptureSummarizer.summary(
            moves: moves.map { (uci: $0, san: "") },
            fens: historyFens,
            ply: moves.count)
    }

    var body: some View {
        VStack(spacing: 10) {
            playerRow(isOpponent: true)
            BoardView(
                fen: fen,
                flipped: playerColor == "b",
                lastMove: lastMove,
                selectedSquare: selectedSquare,
                legalTargets: legalTargets,
                interactive: playerTurn,
                onSquareTap: handleTap,
                onSquareDrag: handleDrag)
                .aspectRatio(1, contentMode: .fit)
            playerRow(isOpponent: false)
            if !pendingPromotion.isEmpty {
                promotionPicker
            }
            controls
        }
        .padding()
        .navigationTitle("Play vs Stockfish")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showSetup) { setupSheet }
        .alert(outcomeTitle, isPresented: Binding(
            get: { outcome != nil },
            set: { if !$0 { /* the result stays until a new game */ } }
        )) {
            Button("New Game") { newGame() }
            Button("Close", role: .cancel) { }
        }
        .onAppear { newGame() }
        // Clock tick: half-second resolution; flagfall loses.
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard outcome == nil, !showSetup, clockMainSeconds != nil else { continue }
                let side = sideToMove
                timeLeft[side, default: 0] -= 0.5
                if timeLeft[side]! <= 0 {
                    timeLeft[side] = 0
                    outcome = side == "w" ? .blackWins : .whiteWins
                    endReason = "timeout"
                }
            }
        }
    }

    // MARK: Status & controls

    private var outcomeTitle: String {
        guard let outcome else { return "" }
        switch outcome {
        case .whiteWins: return playerColor == "w" ? "You win! 🎉" : "Stockfish wins"
        case .blackWins: return playerColor == "b" ? "You win! 🎉" : "Stockfish wins"
        case .draw: return "Draw"
        case .ongoing: return ""
        @unknown default: return ""
        }
    }

    /// One side's label beside the board: the opponent's row names Stockfish
    /// with the difficulty ("Stockfish (Casual)"), the player's row says "You".
    /// Each carries its own clock; the opponent's also shows the thinking
    /// indicator and the result when the game ends.
    private func playerRow(isOpponent: Bool) -> some View {
        let color = isOpponent ? (playerColor == "w" ? "b" : "w") : playerColor
        let info = captureInfo
        let isWhiteSide = color == "w"
        return HStack {
            if isOpponent {
                Text("Stockfish (\(strength.rawValue))")
                    .font(.subheadline.weight(.semibold))
                if outcome != nil {
                    Label(outcomeTitle, systemImage: "flag.checkered")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                } else if thinking {
                    ProgressView().controlSize(.small)
                    Text("thinking…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("You")
                    .font(.subheadline.weight(.semibold))
                if outcome == nil, !thinking {
                    Text("Your move")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            // Captured pieces and the material chip, as in the review.
            CaptureChips(
                pieces: isWhiteSide ? info.byWhite : info.byBlack,
                ahead: isWhiteSide ? max(0, info.materialDiff) : max(0, -info.materialDiff))
            Spacer()
            if clockMainSeconds != nil {
                clockLabel(color)
            }
        }
    }

    private func clockLabel(_ color: String) -> some View {
        let seconds = max(0, timeLeft[color] ?? 0)
        let minutes = Int(seconds) / 60
        let rest = Int(seconds) % 60
        return Text("\(minutes):\(String(format: "%02d", rest))")
            .font(.subheadline.monospacedDigit().weight(.medium))
            .foregroundStyle(seconds < 30 ? .red : .primary)
    }

    private var controls: some View {
        HStack(spacing: 12) {
            Button("Undo") { undo() }
                .disabled(thinking || historyFens.count < 2 || outcome != nil)
            Button("Resign", role: .destructive) { resign() }
                .disabled(outcome != nil)
            Button("New Game") { showSetup = true }
            // Once the game is over, review it like any downloaded game:
            // analysis, classification, training pauses, exploration.
            if outcome != nil, !moves.isEmpty {
                NavigationLink {
                    if let game = playedGame {
                        GameReviewView(game: game, profile: playedProfile)
                    }
                } label: {
                    Text("Review")
                }
            }
            Spacer()
        }
        .font(.subheadline)
    }

    // MARK: Post-game review

    /// The played game as a reviewable record. Available once the game has
    /// an outcome; the SAN list and end reason feed the review's replay,
    /// end dialog, and crown. The id is stable per game, so re-opening the
    /// review reuses the stored analysis instead of re-running the engine.
    private var playedGame: GameRecord? {
        guard outcome != nil, !moves.isEmpty else { return nil }
        let result: GameResult
        switch outcome {
        case .whiteWins: result = .whiteWin
        case .blackWins: result = .blackWin
        case .draw: result = .draw
        case .ongoing, .none: return nil
        }
        let stockfish = "Stockfish (\(strength.rawValue))"
        return GameRecord(
            id: "play-\(gameId)",
            platform: .play,
            url: nil,
            white: playerColor == "w" ? "You" : stockfish,
            black: playerColor == "w" ? stockfish : "You",
            whiteRating: nil, blackRating: nil,
            result: result,
            timeControl: clockMainSeconds.map { "\(Int($0))+\(Int(clockIncrementSeconds))" },
            endTime: Date(),
            startFen: nil,
            pgnMoves: sanMoves,
            endReason: endReason)
    }

    /// The perspective profile for the review: the handle "You" matches the
    /// record's player side, so results, explanations, and training pauses
    /// all read from the player's point of view. Analyses cache under
    /// play/you/<game id>.
    private var playedProfile: PlayerProfile {
        PlayerProfile(platform: .play, username: "You", displayName: "You",
                      addedAt: Date(), gameCount: 1)
    }

    // MARK: Setup

    private var setupSheet: some View {
        VStack(spacing: 18) {
            Text("New Game")
                .font(.headline)
            Picker("Your Color", selection: $playerColor) {
                Text("White").tag("w")
                Text("Black").tag("b")
            }
            .pickerStyle(.segmented)

            Picker("Opponent", selection: $strength) {
                ForEach(Strength.allCases) { s in
                    Text(s.rawValue).tag(s)
                }
            }
            .pickerStyle(.segmented)

            // Main time × increment: two pickers cover the whole
            // combination matrix. The increment only applies with a clock.
            Picker("Main Time", selection: $clockMainSeconds) {
                ForEach(Array(clockMainTimes.enumerated()), id: \.offset) { _, option in
                    Text(option.label).tag(option.seconds)
                }
            }

            Picker("Increment", selection: $clockIncrementSeconds) {
                ForEach(Array(clockIncrements.enumerated()), id: \.offset) { _, option in
                    Text(option.label).tag(option.seconds)
                }
            }
            .disabled(clockMainSeconds == nil)

            Button("Start Game") {
                showSetup = false
                newGame()
            }
            .buttonStyle(.borderedProminent)
        }
        .padding()
        .presentationDetents([.height(400)])
    }

    // MARK: Game flow

    private func newGame() {
        engineTask?.cancel()
        engineTask = nil
        // Interrupt any in-flight search so the next game's first reply is
        // not queued behind a stale one, and reset the board engine in place
        // (rebuilding it cost 100 ms+ on the main thread).
        searchEngineHolder.engine?.stop()
        try? engine.borrowing().setFen(fen: Fen.startpos)
        historyFens = [Fen.startpos]
        moves = []
        sanMoves = []
        endReason = nil
        gameId = UUID().uuidString
        outcome = nil
        thinking = false
        selectedSquare = nil
        legalTargets = []
        pendingPromotion = []
        let seconds = clockMainSeconds ?? 0
        timeLeft = ["w": seconds, "b": seconds]
        if playerColor == "b" {
            // Engine (White) moves first.
            scheduleEngineMove()
        }
    }

    private func resign() {
        outcome = playerColor == "w" ? .blackWins : .whiteWins
        endReason = "resigned"
    }

    /// Append the SAN of the move about to be played (the engine sits at the
    /// pre-move position; promotions match on the four-square prefix since
    /// the piece suffix is the same in both notations' UCI forms).
    private func recordSan(for uci: String) {
        let prefix = String(uci.prefix(4))
        let san = engine.borrowing().legalMovesDetailed()
            .first { String($0.uci.prefix(4)) == prefix }?.san ?? uci
        sanMoves.append(san)
    }

    private func undo() {
        // Pop back to the most recent position where the PLAYER is to move,
        // undoing the engine's reply along with the player's move. When the
        // engine is mid-reply the same walk lands before the player's move.
        guard historyFens.count >= 2 else { return }
        var i = historyFens.count - 1
        if Fen.sideToMove(historyFens[i]) == playerColor { i -= 1 }
        while i > 0 && Fen.sideToMove(historyFens[i]) != playerColor { i -= 1 }
        historyFens = Array(historyFens.prefix(i + 1))
        // Moves stay parallel to the FEN history: i transitions remain.
        moves = Array(moves.prefix(i))
        sanMoves = Array(sanMoves.prefix(i))
        outcome = nil
        selectedSquare = nil
        legalTargets = []
        pendingPromotion = []
        syncEngine()
        // Defensive: if the landing position is not the player's turn (e.g.
        // undoing before Black's first reply), let the engine play on.
        if sideToMove != playerColor, outcome == nil { scheduleEngineMove() }
    }

    private func syncEngine() {
        // Reset in place: constructing a fresh engine on every undo was a
        // 100 ms+ hitch on the main thread.
        try? engine.borrowing().setFen(fen: fen)
    }

    private func checkOutcome() {
        let result = gameOutcome(fen: fen)
        if result != .ongoing {
            outcome = result
            // The engine reports the winner, not the method: a dead end with
            // no legal moves is stalemate, any other decisive result is
            // checkmate (resignation and flagfall set their own reasons).
            endReason = result == .draw ? "stalemate" : "checkmate"
            engineTask?.cancel()
        }
    }

    private func finishPlayerMove(_ uci: String) {
        let before = fen
        recordSan(for: uci)
        try? engine.borrowing().makeMove(uci: uci)
        let after = engine.borrowing().getFen()
        playSoundForMove(before: before, after: after)
        historyFens.append(after)
        moves.append(uci)
        // Increment the mover's clock.
        if clockIncrementSeconds > 0 {
            timeLeft[playerColor, default: 0] += clockIncrementSeconds
        }
        selectedSquare = nil
        legalTargets = []
        checkOutcome()
        if outcome == nil, sideToMove != playerColor {
            scheduleEngineMove()
        }
    }

    // MARK: Move sounds

    /// A move that delivers check announces itself: the check tone replaces
    /// the impact sound instead of layering on top of it. Otherwise a capture
    /// shrinks the piece count (covers en passant too); anything else is a
    /// quiet move sound. `after` is the position the move produced — `fen`
    /// itself still lags until the caller appends it.
    private func playSoundForMove(before: String, after: String) {
        if IllegalMoveExplanation.isKingInCheck(fen: after) {
            SoundManager.shared.play(.check)
            return
        }
        let captured = Self.pieceCount(before) > Self.pieceCount(after)
        SoundManager.shared.play(captured ? .capture : .move)
    }

    private static func pieceCount(_ fen: String) -> Int {
        fen.split(separator: " ").first?.filter("KQRBNPkqrbnp".contains).count ?? 0
    }

    // MARK: Engine opponent

    private func scheduleEngineMove() {
        guard outcome == nil, !thinking else { return }
        thinking = true
        let positionFen = fen
        let mover = sideToMove
        let movetime = strength.movetimeMs
        let maxDepth = strength.maxDepth
        // One engine for the whole game: construction costs 100 ms+ per
        // call, dwarfing the weak tiers' budgets. The holder is a class
        // reference read here on the main actor; the engine itself is
        // created and used entirely inside the detached task.
        let holder = searchEngineHolder
        engineTask = Task {
            let uci: String? = await Task.detached(priority: .userInitiated) {
                let search = holder.borrowing()
                try? search.setFen(fen: positionFen)
                guard let result = try? search.analyze(limits: SearchLimits(
                    depth: maxDepth ?? 0, movetimeMs: movetime, softNodes: 0, hardNodes: 0)),
                    !result.bestMove.isEmpty else { return nil }
                return result.bestMove
            }.value
            guard !Task.isCancelled else { return }
            await MainActor.run {
                thinking = false
                guard outcome == nil, sideToMove == mover, fen == positionFen else { return }
                guard let uci else {
                    // No move found: treat as a terminal position check.
                    checkOutcome()
                    return
                }
                try? engine.borrowing().setFen(fen: positionFen)
                // Deliberate weakness: weak tiers sometimes play a uniformly
                // random legal move instead of the search's choice.
                var chosen = uci
                if strength.randomMoveChance > 0,
                   Double.random(in: 0..<1) < strength.randomMoveChance,
                   let random = engine.borrowing().legalMovesDetailed().randomElement() {
                    chosen = random.uci
                }
                recordSan(for: chosen)
                try? engine.borrowing().makeMove(uci: chosen)
                let after = engine.borrowing().getFen()
                playSoundForMove(before: positionFen, after: after)
                historyFens.append(after)
                moves.append(chosen)
                if clockIncrementSeconds > 0 {
                    timeLeft[mover, default: 0] += clockIncrementSeconds
                }
                checkOutcome()
            }
        }
    }

    // MARK: Board interaction

    private func handleTap(_ square: String) {
        guard playerTurn else { return }
        if selectedSquare == nil {
            syncEngine()
            let moves = engine.borrowing().legalMovesDetailed().filter { $0.uci.hasPrefix(square) }
            guard !moves.isEmpty else { return }
            selectedSquare = square
            legalTargets = moves.map { String($0.uci.dropFirst(2)) }
            return
        }
        attemptMove(from: selectedSquare!, to: square)
    }

    private func handleDrag(_ from: String, _ to: String) {
        guard playerTurn else { return }
        attemptMove(from: from, to: to)
    }

    private func attemptMove(from: String, to: String) {
        selectedSquare = nil
        legalTargets = []
        syncEngine()
        let prefix = from + to
        let candidates = engine.borrowing().legalMovesDetailed()
            .filter { $0.uci == prefix || $0.uci.hasPrefix(String(prefix.prefix(4))) }
        if candidates.count > 1 {
            // Promotion: ask which piece instead of defaulting.
            pendingPromotion = candidates
            return
        }
        guard let chosen = candidates.first else { return }
        finishPlayerMove(chosen.uci)
    }

    // MARK: Promotion picker

    /// One button per legal promotion, drawn with the player's piece art
    /// (SAN's trailing letter is always uppercase, so the color comes from
    /// the player's side).
    private var promotionPicker: some View {
        let order = ["q", "r", "b", "n"]
        let sorted = pendingPromotion.sorted {
            (order.firstIndex(of: String($0.san.suffix(1))) ?? 9)
                < (order.firstIndex(of: String($1.san.suffix(1))) ?? 9)
        }
        return HStack(spacing: 14) {
            Text("Promote to:")
                .font(.subheadline.weight(.medium))
            ForEach(sorted, id: \.uci) { move in
                let glyph = promotionGlyph(move)
                Button {
                    let uci = move.uci
                    pendingPromotion = []
                    finishPlayerMove(uci)
                } label: {
                    ZStack {
                        // Chip follows the piece: black pieces get a
                        // near-white background (as in CaptureChips), so a
                        // Black player's promotion options stay visible.
                        Circle()
                            .fill(glyph.isUppercase
                                  ? Color.white.opacity(0.16)
                                  : Color.white.opacity(0.95))
                        ChessPieceShape(piece: glyph)
                            .padding(3)
                    }
                    .frame(width: 34, height: 34)
                }
                .buttonStyle(.plain)
            }
            Button {
                pendingPromotion = []
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 6)
    }

    private func promotionGlyph(_ move: EngineMove) -> Character {
        let letter = Character(String(move.san.suffix(1)))
        return playerColor == "b" ? Character(String(letter).lowercased()) : letter
    }
}

/// Builds the search engine once and hands it out. Constructing a Stockfish
/// engine — network load, transposition-table allocation — costs 100 ms or
/// more, and play mode searches one move at a time; the old per-move
/// construction added that cost to every single reply. Access is main-actor
/// (the holder is read there; searches are serialized by the `thinking`
/// guard), and the FFI engine mutex plus `stop()` keep concurrent use safe.
final class SearchEngineHolder: @unchecked Sendable {
    var engine: ChessEngine?

    func borrowing() -> ChessEngine {
        if let engine { return engine }
        let engine = EnginePool.shared.acquire()
        engine.setThreads(threads: UInt32(min(4, max(2, ProcessInfo.processInfo.activeProcessorCount))))
        engine.setHash(megabytes: 16)
        self.engine = engine
        return engine
    }

    deinit {
        if let engine { EnginePool.shared.release(engine) }
    }
}
