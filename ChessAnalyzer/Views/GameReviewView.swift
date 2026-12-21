import SwiftUI

/// A game replayed through the Rust engine: UCI moves paired with their SAN,
/// the position FENs, and any replay error.
private struct ReplayOutcome {
    var moves: [(uci: String, san: String)]
    var fens: [String]
    var errorMessage: String?
}

/// A move played outside the game's main line — either beyond the game's
/// final position or branched off mid-game. Steps form one linear line that
/// diverges from the game at `GameReviewView.explorationRoot`.
private struct ExplorationStep: Identifiable {
    let id = UUID()
    let uci: String
    let san: String
    /// Position after this move.
    let fen: String
    /// Engine suggestion at this position (nil while searching).
    var bestUci: String?
    var bestSan: String?
    /// Engine result for this step's position (nil while searching), in the
    /// raw search-score form `classifyExploredMove` expects.
    var evalScore: Int32?
    var evalMate: Int32?
    /// chess.com-style classification of the move that led here, computed
    /// like a real game move once both neighbouring evaluations are known.
    var classification: MoveClassification?
}

/// The engine's evaluation of the position an explored line branches off
/// from, so the first explored move can be classified.
private struct RootEval {
    let root: Int
    let score: Int32
    let mate: Int32
    let best: String?
}

/// One "find the better move" practice session, paused at a bad move.
struct TrainingSession: Equatable {
    /// 1-based ply of the bad move being reviewed.
    var ply: Int
    enum Phase: Equatable {
        case asking(userMove: String?)
        case result(userMove: String, correct: Bool)
    }
    var phase: Phase = .asking(userMove: nil)
}

struct GameReviewView: View {
    @EnvironmentObject private var model: AppModel
    let game: GameRecord
    let profile: PlayerProfile

    @State private var replay: ReplayOutcome?
    @State private var replayError: String?
    @State private var ply = 0
    /// The stored analysis record, loaded on entry. The displayed analysis
    /// prefers the model's live record, which grows move by move during a
    /// run.
    @State private var storedAnalysis: GameAnalysis?

    /// The analysis to display: the live progressive record while a run is
    /// publishing one, otherwise the stored record.
    private var analysis: GameAnalysis? {
        model.liveAnalyses[AppModel.analysisKey(game)] ?? storedAnalysis
    }
    @State private var autoPlaying = false
    @State private var autoPlayTask: Task<Void, Never>?
    @State private var training: TrainingSession?
    @State private var trainedPlies: Set<Int> = []
    @State private var selectedSquare: String?
    @State private var legalTargets: [String] = []
    @State private var celebrate = false
    /// Moves played outside the game's main line — positions that were not
    /// actually played, analyzed on demand with best-move arrows and
    /// chess.com-style classifications. Displayed as a row below the game's
    /// move strip.
    @State private var exploration: [ExplorationStep] = []
    /// Game ply the explored line diverges at (nil when no line exists).
    @State private var explorationRoot: Int?
    /// 1-based index into `exploration` while browsing the explored line;
    /// nil means the game's main line is being browsed at `ply`.
    @State private var linePly: Int?
    /// Evaluation of the branch-off position, cached per root.
    @State private var rootEval: RootEval?
    /// Engine suggestion at the game's final position (computed lazily).
    @State private var endBestUci: String?
    @State private var endBestSan: String?
    @State private var endBestLoading = false
    /// Toggled by the Flip board button; default orientation shows the
    /// player's own side at the bottom.
    @State private var boardFlipped = false

    /// Transient explanation of an attempted illegal move ("b1 is illegal
    /// because the king is in check."), auto-dismissed after a few seconds.
    @State private var illegalMoveNote: String?
    @State private var illegalMoveToken = UUID()
    /// How the game ended, shown in a modal when the final position is first
    /// reached (nil while hidden). Shown once per visit to the game.
    @State private var endOfGameAlert: String?
    @State private var endDialogShown = false

    /// UI-side engine instance for board interaction in training mode
    /// (short setFen/legalMoves calls only).
    private let engine = ChessEngine()

    // MARK: Derived state

    private var moves: [(uci: String, san: String)] { replay?.moves ?? [] }
    private var fens: [String] { replay?.fens ?? [] }

    /// The explored-line step on screen, when browsing the variation row.
    private var currentLineStep: ExplorationStep? {
        guard let linePly, linePly >= 1, linePly <= exploration.count else { return nil }
        return exploration[linePly - 1]
    }

    private var currentFen: String {
        if let step = currentLineStep { return step.fen }
        guard ply < fens.count else { return fens.last ?? Fen.startpos }
        return fens[ply]
    }

    private var currentAssessment: MoveAssessment? {
        guard linePly == nil, ply >= 1, ply <= moves.count else { return nil }
        return assessment(at: ply)
    }

    /// The analysis to display. A stale one — from a different engine build
    /// or a speed this game is not set to — is hidden while its refresh
    /// runs, so outdated badges and explanation wording never appear next to
    /// the progress bar. Entering review directly (e.g. via resume) used to
    /// show the old text until re-analysis finished.
    private var displayedAnalysis: GameAnalysis? {
        guard let analysis else { return nil }
        if analysis.needsRefresh(desiredSpeedMs: AppModel.desiredSpeedMs(for: game)),
           case .running = analysisState { return nil }
        return analysis
    }

    /// Assessment for a 1-based ply (the FFI records carry UInt32 plies).
    private func assessment(at ply: Int) -> MoveAssessment? {
        displayedAnalysis?.plies.first(where: { Int($0.ply) == ply })
    }

    private var gameAnalysisKey: String { AppModel.analysisKey(game) }

    /// Set (or clear, nil) this game's speed override and re-run its
    /// analysis at the new speed. A stale stored analysis is hidden while
    /// the refresh runs, so the badges never show the old speed's results.
    private func setGameSpeed(_ name: String?) {
        AnalysisSettings.setSpeedOverride(name, gameKey: gameAnalysisKey)
        storedAnalysis = nil
        model.analyze(game, profile: profile, force: true)
    }

    private var lastMove: (from: String, to: String)? {
        let uci: String
        if let step = currentLineStep {
            uci = step.uci
        } else {
            guard ply >= 1, ply <= moves.count else { return nil }
            uci = moves[ply - 1].uci
        }
        guard uci.count >= 4 else { return nil }
        return (String(uci.prefix(2)), String(uci.suffix(2)))
    }

    /// The best-move arrow shown while a training result is displayed.
    private var bestArrow: (from: String, to: String)? {
        guard let training, case .result = training.phase,
              let assessment = assessment(at: training.ply),
              let best = assessment.bestUci, best.count >= 4 else { return nil }
        return (String(best.prefix(2)), String(best.dropFirst(2).prefix(2)))
    }

    /// Best-move arrow at or beyond the game's end: the engine suggestion
    /// for the final position and for explored-line positions.
    private var suggestionArrow: (from: String, to: String)? {
        guard training == nil else { return nil }
        let best: String?
        if currentLineStep != nil {
            best = currentLineStep?.bestUci
        } else if ply == moves.count {
            best = endBestUci
        } else {
            return nil
        }
        guard let best, best.count >= 4 else { return nil }
        return (String(best.prefix(2)), String(best.dropFirst(2).prefix(2)))
    }

    private var analysisState: AnalysisState {
        model.analysisState(for: game)
    }

    // MARK: Body

    var body: some View {
        Group {
            if let replayError {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                    Text("Cannot replay this game").font(.headline)
                    Text(replayError)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding()
            } else if replay == nil {
                ProgressView("Replaying game…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                reviewBody
            }
        }
        .navigationTitle(resultTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // This game's own analysis speed: an override that survives
            // syncs and re-downloads (keyed by game id), defaulting to the
            // global setting. Changing it re-runs this game only.
            Menu {
                Button {
                    setGameSpeed(nil)
                } label: {
                    if AnalysisSettings.speedOverride(gameKey: gameAnalysisKey) == nil {
                        Label("Default (\(AnalysisSettings.speedName))", systemImage: "checkmark")
                    } else {
                        Text("Default (\(AnalysisSettings.speedName))")
                    }
                }
                Divider()
                ForEach(Array(AnalysisSettings.movetimeDefaults.keys).sorted(), id: \.self) { name in
                    Button {
                        setGameSpeed(name)
                    } label: {
                        if AnalysisSettings.resolvedSpeedName(gameKey: gameAnalysisKey) == name {
                            Label(name, systemImage: "checkmark")
                        } else {
                            Text(name)
                        }
                    }
                }
            } label: {
                Label("Speed", systemImage: "speedometer")
            }
        }
        .task { await load() }
        .onReceive(NotificationCenter.default.publisher(for: .analysisDidComplete)) { note in
            if let key = note.object as? String, key == AppModel.analysisKey(game) {
                Task {
                    storedAnalysis = await model.fetchAnalysis(game, profile: profile)
                    // Analysis can finish while the user is parked on a move.
                    // Pauses fire on navigation, so re-check the current
                    // position now that its classification exists — otherwise
                    // a blunder sitting under the board would never pause.
                    maybeStartTraining()
                }
            }
        }
        .onDisappear {
            autoPlayTask?.cancel()
            SpeechManager.shared.stop()
        }
        .onChange(of: ply) { newValue in
            // First arrival at the final position: compute the suggestion
            // arrow lazily (guarded against repeat work).
            if newValue == moves.count {
                analyzeEndPosition()
                maybeShowEndOfGameDialog()
            }
        }
        .onChange(of: analysis?.plies.count ?? 0) { _ in
            // The live record grows move by move during a run: re-check the
            // parked position so a blunder pauses the moment its evaluation
            // lands, even if the user got there before the analysis did.
            maybeStartTraining()
        }
        .alert(endOfGameAlert ?? "", isPresented: Binding(
            get: { endOfGameAlert != nil },
            set: { if !$0 { endOfGameAlert = nil } }
        )) {
            Button("OK", role: .cancel) { endOfGameAlert = nil }
        }
    }

    private var resultTitle: String {
        let myColor = game.color(of: profile.username)
        return "vs \(opponentName) · \(game.result.label)\(myColor.map { " (\($0 == "w" ? "White" : "Black"))" } ?? "")"
    }

    private var opponentName: String {
        game.white.lowercased() == profile.username.lowercased() ? game.black : game.white
    }

    /// iPad (regular width) gets the board beside a sidebar of controls;
    /// phones keep the single scrolling column.
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var reviewBody: some View {
        ScrollView {
            if horizontalSizeClass == .regular {
                HStack(alignment: .top, spacing: 24) {
                    VStack(spacing: 12) {
                        statusBar
                        playerRow(color: topColor, isTop: true)
                        boardSection
                        playerRow(color: bottomColor, isTop: false)
                        if let promo = pendingPromotion {
                            promotionPicker(promo)
                        }
                        currentMoveBanner
                    }
                    .frame(maxWidth: .infinity)

                    VStack(spacing: 12) {
                        if let illegalMoveNote {
                            illegalMoveNoteView(illegalMoveNote)
                        }
                        if let congrats = congratulations {
                            congratulationPanel(congrats)
                        }
                        if displayedAnalysis != nil {
                            MoveBadgeLegend()
                        }
                        moveStrip
                        transport
                        if let training {
                            trainingPanel(training)
                        }
                    }
                    .frame(width: 360)
                }
            } else {
                VStack(spacing: 12) {
                    statusBar
                    playerRow(color: topColor, isTop: true)
                    boardSection
                    playerRow(color: bottomColor, isTop: false)
                    if let promo = pendingPromotion {
                        promotionPicker(promo)
                    }
                    currentMoveBanner
                    if let illegalMoveNote {
                        illegalMoveNoteView(illegalMoveNote)
                    }
                    if let congrats = congratulations {
                        congratulationPanel(congrats)
                    }
                    if displayedAnalysis != nil {
                        MoveBadgeLegend()
                    }
                    moveStrip
                    transport
                    if let training {
                        trainingPanel(training)
                    }
                }
            }
        }
        .padding(.horizontal)
        .padding(.bottom, 24)
    }

    private func illegalMoveNoteView(_ note: String) -> some View {
        Text(note)
            .font(.caption.weight(.medium))
            .foregroundStyle(.orange)
            .frame(maxWidth: .infinity, alignment: .center)
            .multilineTextAlignment(.center)
    }

    // MARK: Orientation & player sides

    /// The profile player's side, defaulting to White when the game record
    /// doesn't match the username.
    private var playerColor: String? { game.color(of: profile.username) }

    /// Which color sits at the bottom: the player's side, swapped while the
    /// Flip Board toggle is on.
    private var bottomColor: String {
        let preferred = playerColor ?? "w"
        return boardFlipped ? (preferred == "w" ? "b" : "w") : preferred
    }

    private var topColor: String { bottomColor == "w" ? "b" : "w" }

    private func playerName(_ color: String) -> String {
        color == "w" ? game.white : game.black
    }

    private func playerRating(_ color: String) -> Int? {
        color == "w" ? game.whiteRating : game.blackRating
    }

    // MARK: Captured pieces & material

    /// Captures at every ply of the game, computed once when the replay
    /// loads (CaptureSummarizer.prefixSummaries). The review re-renders on
    /// every analysis publish; re-walking the move list and re-parsing
    /// every FEN on each render is wasted work, so the player rows just
    /// index this table by `ply`.
    @State private var capturePrefixes: [CaptureInfo] = []

    /// Pieces a side captured plus the "+N" material chip when ahead.
    @ViewBuilder
    private func captureBadges(color: String) -> some View {
        let info = capturePrefixes.indices.contains(ply) ? capturePrefixes[ply] : CaptureInfo()
        let pieces = color == "w" ? info.byWhite : info.byBlack
        let ahead = color == "w" ? info.materialDiff > 0 : info.materialDiff < 0
        if !pieces.isEmpty || ahead {
            HStack(spacing: 2) {
                ForEach(Array(pieces.enumerated()), id: \.offset) { _, piece in
                    // A faint disc behind each glyph: black captured pieces
                    // otherwise sink into the app's dark background.
                    ZStack {
                        Circle()
                            .fill(Color.white.opacity(0.16))
                        ChessPieceShape(piece: piece)
                            .padding(2)
                    }
                    .frame(width: 17, height: 17)
                }
                if ahead {
                    Text("+\(abs(info.materialDiff))")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Theme.accent)
                        .padding(.leading, 2)
                }
            }
        }
    }

    /// One player's label on the side of the board they played on.
    private func playerRow(color: String, isTop: Bool) -> some View {
        HStack {
            Text(playerName(color))
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            if let rating = playerRating(color) {
                Text("(\(rating))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if color == playerColor {
                Text("You")
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Theme.accent.opacity(0.2), in: Capsule())
                    .foregroundStyle(Theme.accent)
            }
            captureBadges(color: color)
            Spacer()
            if !isTop {
                Button {
                    boardFlipped.toggle()
                } label: {
                    Label("Flip board", systemImage: "flip.horizontal")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: Sections

    /// The review surfaces analysis status while it runs; finished analyses
    /// show their classifications inline instead.
    private var statusBar: some View {
        HStack {
            if displayedAnalysis == nil {
                analysisStatusView
            }
            Spacer()
        }
    }

    @ViewBuilder
    private var analysisStatusView: some View {
        switch analysisState {
        case .running(let fraction):
            HStack(spacing: 6) {
                ProgressView(value: fraction).frame(width: 70)
                Text("Analyzing \(Int(fraction * 100))%")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .failed:
            Button("Analysis failed — retry") { model.analyze(game, profile: profile) }
                .font(.caption)
                .foregroundStyle(.red)
        default:
            Button("Analyze") { model.analyze(game, profile: profile) }
                .font(.caption.bold())
        }
    }

    private var boardSection: some View {
        HStack(spacing: 6) {
            EvalBar(
                whiteShare: currentEvalShare,
                evalCp: currentEvalCp,
                mateIn: currentMateIn,
                whiteAtBottom: bottomColor == "w",
                // Labels read from the player's side; an unattributable
                // record falls back to the White frame.
                playerIsWhite: game.color(of: profile.username) != "b"
            )
            BoardView(
                fen: trainingBoardFen ?? currentFen,
                flipped: bottomColor == "b",
                crownSquare: winnerKingSquare,
                lastMove: training == nil ? lastMove : nil,
                selectedSquare: selectedSquare,
                legalTargets: legalTargets,
                highlightSquares: trainingHighlight,
                arrow: bestArrow ?? suggestionArrow,
                interactive: true,
                moveMark: training == nil ? boardMark : nil,
                onSquareTap: handleBoardTap,
                onSquareDrag: handleBoardDrag
            )
        }
    }

    /// Evaluation of the position on the board, from White's perspective:
    /// the played move's resulting position during playback, or the
    /// pre-move position while a training pause is up. The records carry
    /// mover-relative centipawns, so flip the sign for Black's moves.
    private var currentEvalCp: Int {
        // Explored positions carry their own engine result; the search score
        // is from the position's side-to-move perspective, so flip it to
        // White's frame for the bar.
        if let step = currentLineStep, let score = step.evalScore {
            return step.fen.split(separator: " ").dropFirst().first == Substring("w")
                ? Int(score) : -Int(score)
        }
        guard let assessment = training.map({ assessment(at: $0.ply) }) ?? currentAssessment else { return 0 }
        let cp = training == nil ? assessment.evalAfterCp : assessment.evalBeforeCp
        return assessment.color == "w" ? Int(cp) : -Int(cp)
    }

    /// Maps the evaluation to the bar's white share with a logistic curve;
    /// mate-scale values saturate the bar at either end.
    private var currentEvalShare: Double {
        1.0 / (1.0 + exp(-Double(currentEvalCp) / 300.0))
    }

    /// Moves until mate for the position on screen, for the bar's "M3"
    /// label: explored positions carry the engine's mate distance directly;
    /// game-line assessments carry it inside the normalized ±9000+ scale.
    private var currentMateIn: Int? {
        if let step = currentLineStep {
            guard let mate = step.evalMate, mate != 0 else { return nil }
            return Int(abs(mate))
        }
        guard training == nil, let assessment = currentAssessment else { return nil }
        let cp = Int(assessment.evalAfterCp)
        return abs(cp) >= 9000 ? abs(cp) - 9000 : nil
    }

    /// Square of the winner's king in the position on screen, for the gold
    /// crown marker. The crown marks an outcome, so it appears only while
    /// viewing the game's final position — never mid-playback, during a
    /// training pause, or for draws/unknown-result games.
    private var winnerKingSquare: String? {
        guard training == nil, linePly == nil, ply >= moves.count, !moves.isEmpty else { return nil }
        let winnerColor: String?
        switch game.result {
        case .whiteWin: winnerColor = "w"
        case .blackWin: winnerColor = "b"
        case .draw, .unknown: winnerColor = nil
        }
        guard let winnerColor else { return nil }
        let king = winnerColor == "w" ? Character("K") : Character("k")
        let placement = Fen.placement(currentFen) ?? [:]
        return placement.first(where: { $0.value == king })?.key
    }

    /// chess.com-style classification badge for the move on screen
    /// (playback only; the training board shows the pre-move position).
    private var boardMark: (glyph: String, tint: Color)? {
        let classification = currentLineStep?.classification ?? currentAssessment?.classification
        guard let classification, let glyph = classification.boardMarkGlyph else { return nil }
        return (glyph, classification.tint)
    }

    /// From/to squares of the move that triggered the training pause, so the
    /// board shows what was just played while asking for the improvement.
    private var trainingHighlight: [String] {
        guard let training, training.ply >= 1, training.ply - 1 < moves.count else { return [] }
        let uci = moves[training.ply - 1].uci
        guard uci.count >= 4 else { return [] }
        return [String(uci.prefix(2)), String(uci.suffix(2))]
    }

    /// During training the board shows the position *before* the bad move.
    private var trainingBoardFen: String? {
        guard let training, training.ply - 1 < fens.count else { return nil }
        return fens[training.ply - 1]
    }

    private var currentMoveBanner: some View {
        HStack(spacing: 8) {
            if let step = currentLineStep, let root = explorationRoot {
                // An explored move, reviewed like a real game move.
                Text(plyLabel(root + (linePly ?? 1)))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Text(step.san)
                    .font(.headline)
                ClassificationChip(classification: step.classification)
            } else if let assessment = currentAssessment {
                Text(plyLabel(Int(assessment.ply)))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Text(assessment.san)
                    .font(.headline)
                ClassificationChip(classification: assessment.classification)
            } else {
                Text(ply == 0 ? "Start of game" : "Move \(ply)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private func plyLabel(_ ply: Int) -> String {
        let moveNumber = (ply + 1) / 2
        return ply % 2 == 1 ? "\(moveNumber)." : "\(moveNumber)…"
    }

    /// Two rows: the game's main line on top, and — when the user has played
    /// moves that were not actually played — the explored line below it.
    private var moveStrip: some View {
        ScrollViewReader { proxy in
            VStack(alignment: .leading, spacing: 2) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        moveChip(ply: 0, label: "1", san: nil)
                        ForEach(Array(moves.enumerated()), id: \.offset) { index, move in
                            moveChip(
                                ply: index + 1,
                                label: plyLabel(index + 1),
                                san: move.san
                            )
                        }
                    }
                    .padding(.vertical, 4)
                }

                if let root = explorationRoot, !exploration.isEmpty {
                    // The explored line, one row below the game tree.
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            // Branch marker: tapping returns to the game
                            // position the explored line diverges from.
                            Button {
                                jump(to: root)
                            } label: {
                                Text("↪ \(plyLabel(root))")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(Theme.accent)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 4)
                            }
                            .buttonStyle(.plain)
                            ForEach(Array(exploration.enumerated()), id: \.element.id) { index, step in
                                lineChip(index: index + 1, step: step, root: root)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .onChange(of: ply) { newValue in
                withAnimation(.default) { proxy.scrollTo(newValue, anchor: .center) }
            }
            .onChange(of: linePly) { newValue in
                withAnimation(.default) {
                    if let newValue { proxy.scrollTo("line\(newValue)", anchor: .center) }
                }
            }
        }
    }

    private func moveChip(ply: Int, label: String, san: String?) -> some View {
        let assessment = san == nil ? nil : assessment(at: ply)
        let isCurrent = linePly == nil && ply == self.ply
        return Button {
            jump(to: ply)
        } label: {
            chipLabel(label: label, san: san ?? "·", dotColor: assessment?.classification?.tint, isCurrent: isCurrent)
        }
        .buttonStyle(.plain)
        .id(ply)
    }

    /// A chip on the explored-line row; classification dots come from the
    /// explored move's own classification.
    private func lineChip(index: Int, step: ExplorationStep, root: Int) -> some View {
        Button {
            jumpToLine(index)
        } label: {
            chipLabel(label: plyLabel(root + index), san: step.san, dotColor: step.classification?.tint, isCurrent: linePly == index)
        }
        .buttonStyle(.plain)
        .id("line\(index)")
    }

    private func chipLabel(label: String, san: String, dotColor: Color?, isCurrent: Bool) -> some View {
        VStack(spacing: 2) {
            Text(label).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            Text(san).font(.caption.weight(.semibold))
            Circle()
                .fill(dotColor ?? Color.clear)
                .frame(width: 6, height: 6)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(isCurrent ? Color.accentColor.opacity(0.15) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
    }

    private var transport: some View {
        HStack(spacing: 28) {
            transportButton("backward.end.fill", disabled: autoPlaying) { jump(to: 0) }
            transportButton("backward.fill", disabled: autoPlaying) { step(by: -1) }
            // While a training pause is up, playback is halted: show play, and
            // pressing it dismisses the pause and resumes the game.
            transportButton(transportShowsPause ? "pause.fill" : "play.fill") { toggleAutoPlay() }
                .foregroundStyle(transportShowsPause ? Color.accentColor : Color.primary)
            transportButton("forward.fill", disabled: autoPlaying) { step(by: 1) }
            transportButton("forward.end.fill", disabled: autoPlaying) { jump(to: moves.count) }

        }
        .font(.title3)
        .padding(.vertical, 4)
    }

    private func transportButton(_ symbol: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    // MARK: Brilliant-move congratulations

    /// The player's own brilliant move on screen: what to celebrate and why.
    private var congratulations: (san: String, why: String)? {
        guard training == nil,
              linePly == nil,
              let assessment = currentAssessment,
              assessment.classification == .brilliant,
              let playerColor = game.color(of: profile.username)?.lowercased(),
              assessment.color.lowercased() == playerColor else { return nil }
        let why = assessment.explanation
            ?? "The engine's top choice here is \(assessment.bestSan ?? assessment.san)."
        return (assessment.san, why)
    }

    private func congratulationPanel(_ congrats: (san: String, why: String)) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("🎉")
                    .font(.title)
                Text("Brilliant move — \(congrats.san)!!")
                    .font(.headline)
            }
            Text(congrats.why)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14).stroke(Theme.gold.opacity(0.45), lineWidth: 1)
        )
    }

    // MARK: Training panel

    @ViewBuilder
    private func trainingPanel(_ session: TrainingSession) -> some View {
        let assessment = assessment(at: session.ply)
        // Precompute the display strings: interpolated optional-chained
        // expressions inside the view builder exceed the type checker's
        // patience otherwise.
        let bestDisplay = assessment.flatMap(\.bestSan)
        let playedDisplay = assessment.flatMap(\.san)
        VStack(alignment: .leading, spacing: 10) {
            switch session.phase {
            case .asking:
                Label("Try to find a better move.", systemImage: "figure.wave")
                    .font(.headline)
                Text(trainingQuestionText(session, assessment))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

            case .result(let userMove, let correct):
                if correct {
                    HStack(spacing: 8) {
                        Text(celebrate ? "🎉" : "🎯")
                            .font(.largeTitle)
                            .scaleEffect(celebrate ? 1.15 : 1.0)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Great find — \(bestDisplay ?? userMove) is best!")
                                .font(.headline)
                            Text("You spotted the improvement over \(playedDisplay ?? "?").")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .animation(.spring(duration: 0.45), value: celebrate)
                } else {
                    Label("Not quite", systemImage: "xmark.octagon")
                        .font(.headline)
                        .foregroundStyle(.orange)
                    Text("You played \(userMove); the best move was \(bestDisplay ?? "?").")
                        .font(.subheadline)
                }
                if let explanation = assessment?.explanation ?? fallbackExplanation(assessment) {
                    Text(explanation)
                        .font(.subheadline)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
                }

            }

            HStack {
                if case .asking = session.phase {
                    Button("Skip") { endTraining(advance: true) }
                        .font(.subheadline)
                } else {
                    Spacer()
                    Button {
                        endTraining(advance: true)
                    } label: {
                        Text("Continue").bold()
                    }
                    .buttonStyle(.borderedProminent)
                    .font(.subheadline)
                }
            }
        }
        .padding(14)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.gold.opacity(0.25), lineWidth: 1))
    }

    private func classificationSuffix(_ assessment: MoveAssessment?) -> String {
        guard let classification = assessment?.classification else { return "" }
        return " (\(classification.label.lowercased()))"
    }

    /// The pause question, phrased for whose move it actually was: training
    /// pauses on the player's own bad moves by default, so calling those
    /// "your opponent's" moves was wrong half the time.
    private func trainingQuestionText(_ session: TrainingSession, _ assessment: MoveAssessment?) -> String {
        // Same capitalisation rule as the move banner: every move display
        // starts with an uppercase letter, pawn moves included.
        let san = assessment?.san ?? "a move"
        let move = "\(san)\(classificationSuffix(assessment))"
        let playerColor = game.color(of: profile.username)?.lowercased()
        if let playerColor, assessment?.color.lowercased() == playerColor {
            return "You just played \(move). Can you find the best move instead? Tap a piece, then its destination."
        }
        return "Your opponent just played \(move). Can you find the best move for \(moverName(session.ply))? Tap a piece, then its destination."
    }

    private func moverName(_ ply: Int) -> String {
        let color = ply % 2 == 1 ? "White" : "Black"
        return color == "White" ? game.white : game.black
    }

    /// Generic explanation when the engine didn't precompute one.
    private func fallbackExplanation(_ assessment: MoveAssessment?) -> String? {
        guard let bestSan = assessment?.bestSan else { return nil }
        return "The engine's top choice here is \(bestSan)."
    }

    // MARK: Loading

    /// Replay the game's SAN moves through the Rust engine (off the main
    /// actor), zipping the resulting UCI moves with the original SAN.
    private func loadReplay() async -> (moves: [(uci: String, san: String)], fens: [String], errorMessage: String?) {
        await Task.detached(priority: .userInitiated, operation: {
            let result = replayGame(startFen: game.startFen, movesSan: game.pgnMoves)
            guard result.errorMessage == nil, result.failedAtPly == nil else {
                let detail = result.errorMessage ?? "replay failed at ply \(result.failedAtPly.map { Int($0) } ?? -1)"
                return ([(uci: "", san: "")], [], "cannot replay this game: \(detail)")
            }
            let moves = zip(result.moves, game.pgnMoves).map { (uci: $0.0, san: $0.1) }
            return (moves, result.fens, nil)
        }).value
    }

    private func load() async {
        // Start the analysis the moment the game opens — it is the long pole,
        // so it goes before the replay rather than after it.
        storedAnalysis = await model.fetchAnalysis(game, profile: profile)
        if storedAnalysis == nil, case .none = analysisState {
            model.analyze(game, profile: profile)
        } else if let stored = storedAnalysis,
                  stored.needsRefresh(desiredSpeedMs: AppModel.desiredSpeedMs(for: game)) {
            // This game's speed or the engine build changed; refresh in place.
            switch analysisState {
            case .running, .failed: break
            default: model.analyze(game, profile: profile, force: true)
            }
        }
        if replay == nil {
            let outcome = await loadReplay()
            replay = ReplayOutcome(moves: outcome.moves, fens: outcome.fens, errorMessage: outcome.errorMessage)
            replayError = outcome.errorMessage
            capturePrefixes = CaptureSummarizer.prefixSummaries(moves: outcome.moves, fens: outcome.fens)
        }
    }

    // MARK: Navigation

    private func jump(to target: Int) {
        autoPlayTask?.cancel()
        autoPlaying = false
        selectedSquare = nil
        legalTargets = []
        pendingPromotion = nil
        linePly = nil
        // Navigating away from a training pause dismisses it: the board must
        // follow the selected node, not stay pinned to the paused position.
        if let session = training, target != session.ply {
            SpeechManager.shared.stop()
            training = nil
            celebrate = false
        }
        ply = max(0, min(target, moves.count))
        maybeStartTraining()
    }

    /// Browse position `index` (1-based) of the explored line.
    private func jumpToLine(_ index: Int) {
        autoPlayTask?.cancel()
        autoPlaying = false
        selectedSquare = nil
        legalTargets = []
        pendingPromotion = nil
        guard index >= 1, index <= exploration.count else { return }
        // The explored line is outside any training pause: dismiss it so the
        // board follows the selection.
        if training != nil {
            SpeechManager.shared.stop()
            training = nil
            celebrate = false
        }
        linePly = index
    }

    private func step(by delta: Int) {
        if let current = linePly {
            // Step within the explored line; stepping back off its start
            // returns to the game position it diverges from.
            let next = current + delta
            if next >= 1, next <= exploration.count {
                linePly = next
            } else if next < 1 {
                jump(to: explorationRoot ?? moves.count)
            }
            return
        }
        jump(to: ply + delta)
    }

    /// The center transport button shows pause only while playback is
    /// genuinely running (a training pause halts it).
    private var transportShowsPause: Bool {
        autoPlaying && training == nil
    }

    private func toggleAutoPlay() {
        // Auto-play only runs along the game's main line; leave the explored
        // line first.
        linePly = nil
        // After a move has been guessed, play dismisses the training pause
        // and continues playing the game from here.
        if let session = training, case .result = session.phase {
            SpeechManager.shared.stop()
            training = nil
            selectedSquare = nil
            legalTargets = []
            if autoPlaying {
                // The auto-play loop is still alive; it resumes on its own.
                return
            }
        } else if training != nil {
            // Mid-question: answer or skip first.
            return
        }
        if autoPlaying {
            autoPlayTask?.cancel()
            autoPlaying = false
            return
        }
        autoPlaying = true
        autoPlayTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_100_000_000)
                if Task.isCancelled { break }
                await MainActor.run {
                    if ply >= moves.count {
                        autoPlaying = false
                        autoPlayTask?.cancel()
                        return
                    }
                    // Playback must not outrun the engine: hold on the
                    // current move until the analysis has evaluated the next
                    // one. The status bar's progress makes the wait visible.
                    if !isMoveEvaluated(ply + 1) {
                        return
                    }
                    // Training pauses auto-play; it resumes after "Continue".
                    if training == nil {
                        ply += 1
                        maybeStartTraining()
                    }
                }
            }
        }
    }

    /// Whether the analysis has evaluated move `ply` (1-based). With a
    /// running analysis the per-position progress is the signal — positions
    /// are evaluated in order, so the move is ready once at least `ply`
    /// positions are done. With no analysis running (finished, failed, or
    /// never started) playback proceeds rather than stalling forever.
    private func isMoveEvaluated(_ ply: Int) -> Bool {
        if assessment(at: ply) != nil { return true }
        // While a run is publishing records, hold until the record actually
        // contains the move — no progress-fraction guessing. With no run in
        // flight (finished, failed, or never started) proceed rather than
        // stalling forever.
        switch analysisState {
        case .running: return false
        case .none, .complete, .failed: return true
        }
    }

    // MARK: Training flow

    /// Pause on bad moves (mistakes/blunders, optionally inaccuracies) that
    /// haven't been practiced yet.
    private func maybeStartTraining() {
        guard AnalysisSettings.trainingEnabled,
              training == nil, linePly == nil,
              ply >= 1, ply <= moves.count,
              !trainedPlies.contains(ply),
              let assessment = assessment(at: ply),
              let classification = assessment.classification
        else { return }

        let triggers: Set<MoveClassification> = AnalysisSettings.trainingIncludesInaccuracies
            ? [.mistake, .blunder, .inaccuracy]
            : [.mistake, .blunder]
        guard triggers.contains(classification) else { return }

        // By default only the profile player's own moves are practiced; the
        // setting widens it to the opponent's moves as well. Allowlist, not
        // denylist: if the player's side can't be determined from the game
        // record, stay silent rather than pausing on someone else's move.
        if !AnalysisSettings.trainingIncludesOpponentMoves {
            let moverColor = assessment.color.lowercased()
            let playerColor = game.color(of: profile.username)
            guard let playerColor, playerColor == moverColor else { return }
        }

        trainedPlies.insert(ply)
        selectedSquare = nil
        legalTargets = []
        training = TrainingSession(ply: ply)
        speakTrainingQuestion(assessment)
    }

    /// The AI voice's prompt when a pause begins — exactly the on-screen
    /// header, nothing more. Silent when no voice is selected.
    private func speakTrainingQuestion(_ assessment: MoveAssessment) {
        SpeechManager.shared.speak("Try to find a better move.")
    }

    private func endTraining(advance: Bool) {
        SpeechManager.shared.stop()
        training = nil
        selectedSquare = nil
        legalTargets = []
        celebrate = false
        if advance {
            ply += 1
        }
    }

    // MARK: Board interaction

    private func handleBoardTap(_ square: String) {
        if let training {
            guard case .asking = training.phase else { return }
            handleTrainingTap(square)
        } else {
            handleReviewTap(square)
        }
    }

    // MARK: Drag and drop

    private func handleBoardDrag(_ from: String, _ to: String) {
        if let training {
            guard case .asking = training.phase else { return }
            handleTrainingDrag(from, to)
        } else {
            handleReviewDrag(from, to)
        }
    }

    /// Dragging a piece in review: select the dragged piece and, when the
    /// drop square is one of its legal targets, play the move — on the game
    /// line the game's own move advances, anything else branches into the
    /// explored line. An illegal drop just resets the piece.
    private func handleReviewDrag(_ from: String, _ to: String) {
        try? engine.setFen(fen: currentFen)
        let legal = engine.legalMovesDetailed()
        let fromMoves = legal.filter { $0.uci.hasPrefix(from) }
        guard !fromMoves.isEmpty else {
            clearSelection()
            return
        }
        selectedSquare = from
        legalTargets = fromMoves.map { String($0.uci.dropFirst(2)) }

        guard let target = legalTargets.first(where: { $0 == to || $0.hasPrefix(to) }) else {
            // Illegal drop: reset the piece and say why.
            clearSelection()
            showIllegalMoveReason(from: from, to: to, fen: currentFen)
            return
        }

        if linePly == nil, ply < moves.count {
            let gameMove = moves[ply].uci
            let dropped = from + to
            if String(gameMove.prefix(4)) == String(dropped.prefix(4)) {
                jump(to: ply + 1) // also cancels auto-play and clears markers
                return
            }
        }
        exploreMove(from: from, target: target)
    }

    /// Dragging during a training pause: answer with the dragged move when
    /// the drop square is legal; otherwise reset without judging.
    private func handleTrainingDrag(_ from: String, _ to: String) {
        try? engine.setFen(fen: trainingBoardFen ?? currentFen)
        let legal = engine.legalMovesDetailed()
        let targets = legal.filter { $0.uci.hasPrefix(from) }.map { String($0.uci.dropFirst(2)) }
        guard let target = targets.first(where: { $0 == to || $0.hasPrefix(to) }) else {
            clearSelection()
            showIllegalMoveReason(from: from, to: to, fen: trainingBoardFen ?? currentFen)
            return
        }
        submitUserMove(from + target)
    }

    /// Review browsing: tap a piece to see its legal moves as gray markers.
    /// On the game's main line, tapping the game's next move advances; any
    /// other legal move is played as an explored move (added to the row
    /// below the game tree) wherever the user is in the game.
    private func handleReviewTap(_ square: String) {
        if let selectedSquare {
            // Tapping the selected piece again deselects it.
            if square == selectedSquare {
                clearSelection()
                return
            }
            // Tapping a legal target: on the game line, the game's own move
            // advances; everything else branches into the explored line.
            if let target = legalTargets.first(where: { $0 == square || $0.hasPrefix(square) }) {
                if linePly == nil, ply < moves.count {
                    let gameMove = moves[ply].uci
                    let tapped = selectedSquare + square
                    if String(gameMove.prefix(4)) == String(tapped.prefix(4)) {
                        jump(to: ply + 1) // also cancels auto-play and clears markers
                        return
                    }
                }
                exploreMove(from: selectedSquare, target: target)
                return
            }
        }

        // Select a piece that has legal moves from this square, or clear.
        try? engine.setFen(fen: currentFen)
        let legal = engine.legalMovesDetailed()
        let fromSquareMoves = legal.filter { $0.uci.hasPrefix(square) }
        guard !fromSquareMoves.isEmpty else {
            clearSelection()
            return
        }
        selectedSquare = square
        legalTargets = fromSquareMoves.map { String($0.uci.dropFirst(2)) }
    }

    private func clearSelection() {
        selectedSquare = nil
        legalTargets = []
    }

    /// Show why an attempted move is illegal, replacing any previous note;
    /// the note fades on its own after a few seconds.
    private func showIllegalMoveReason(from: String, to: String, fen: String) {
        illegalMoveNote = illegalMoveReason(fen: fen, from: from, to: to)
            ?? "\(to) is not legal in this position."
        illegalMoveToken = UUID()
        let token = illegalMoveToken
        Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if illegalMoveToken == token {
                illegalMoveNote = nil
            }
        }
    }

    // MARK: Post-game exploration

    /// A promotion the user started but has not chosen a piece for yet.
    private struct PendingPromotion: Equatable {
        let options: [EngineMove]
    }
    @State private var pendingPromotion: PendingPromotion?

    /// Play a move that was not actually played: branch off at the current
    /// position, append the move to the explored line, and analyze the new
    /// position for a best-move arrow and classification. A promotion asks
    /// which piece instead of silently defaulting.
    private func exploreMove(from: String, target: String) {
        let uci = from + target
        let legal = engine.legalMovesDetailed()
        let candidates = legal.filter { $0.uci == uci || $0.uci.hasPrefix(String(uci.prefix(4))) }
        if candidates.count > 1 {
            // Promotion: queen, rook, bishop, and knight all share the
            // four-square prefix; let the user pick.
            pendingPromotion = PendingPromotion(options: candidates)
            return
        }
        guard let chosen = candidates.first else {
            clearSelection()
            return
        }
        beginExploredMove(chosen)
    }

    /// Branch off with a fully specified explored move (promotion already
    /// resolved) and analyze the resulting position.
    private func beginExploredMove(_ chosen: EngineMove) {
        pendingPromotion = nil

        // Re-entering the existing line: sitting at the line's root on the
        // game row and tapping the line's first move navigates into it.
        if linePly == nil,
           let root = explorationRoot,
           ply == root,
           exploration.first?.uci == chosen.uci {
            jumpToLine(1)
            return
        }

        do {
            try engine.setFen(fen: currentFen)
            try engine.makeMove(uci: chosen.uci)
            let newFen = engine.getFen()

            // Branching: from the game row a move always starts a fresh line
            // rooted at the current position; from within the line it
            // truncates everything after the current step.
            if let linePly {
                exploration = Array(exploration.prefix(linePly))
            } else {
                explorationRoot = ply
                exploration = []
            }

            exploration.append(
                ExplorationStep(uci: chosen.uci, san: chosen.san, fen: newFen))
            let index = exploration.count - 1
            linePly = index + 1
            selectedSquare = nil
            legalTargets = []
            ensureRootEval()
            analyzeExploration(at: index)
        } catch {
            clearSelection()
        }
    }

    /// The promotion piece picker: one button per legal promotion, drawn
    /// with the mover's piece art. SAN's trailing piece letter is always
    /// uppercase, so the side — and thus the art's color — comes from the
    /// position's side to move.
    @ViewBuilder
    private func promotionPicker(_ pending: PendingPromotion) -> some View {
        let order = ["q", "r", "b", "n"]
        let blackToMove = Fen.sideToMove(currentFen) == "b"
        let sorted = pending.options.sorted {
            (order.firstIndex(of: String($0.san.suffix(1))) ?? 9) < (order.firstIndex(of: String($1.san.suffix(1))) ?? 9)
        }
        HStack(spacing: 14) {
            Text("Promote to:")
                .font(.subheadline.weight(.medium))
            ForEach(sorted, id: \.uci) { move in
                Button {
                    beginExploredMove(move)
                } label: {
                    ZStack {
                        Circle()
                            .fill(Color.white.opacity(0.16))
                        ChessPieceShape(piece: {
                            let letter = Character(String(move.san.suffix(1)))
                            return blackToMove ? Character(String(letter).lowercased()) : letter
                        }())
                            .padding(3)
                    }
                    .frame(width: 34, height: 34)
                }
                .buttonStyle(.plain)
            }
            Button {
                pendingPromotion = nil
                clearSelection()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 6)
    }

    /// An engine configured like the full-game analysis (same thread count
    /// and hash size), so position evaluations from the explored line and
    /// from the game analysis are computed with equal strength — comparable
    /// evaluations, especially mate distances.
    /// Nonisolated: explored-line tasks build one off the main actor, and
    /// it touches no view state.
    nonisolated private func makeAnalysisEngine() -> ChessEngine {
        let search = ChessEngine()
        let threads = min(4, max(2, ProcessInfo.processInfo.activeProcessorCount))
        search.setThreads(threads: UInt32(threads))
        search.setHash(megabytes: 16)
        return search
    }

    /// Search the position after explored move `idx` for the best move and
    /// the position's evaluation, then classify the move that led here.
    private func analyzeExploration(at idx: Int) {
        guard idx >= 0, idx < exploration.count else { return }
        let fen = exploration[idx].fen
        let movetime = AnalysisSettings.movetimeMs
        Task.detached(priority: .userInitiated) {
            let search = makeAnalysisEngine()
            var bestUci: String?
            var bestSan: String?
            var score: Int32?
            var mate: Int32?
            if (try? search.setFen(fen: fen)) != nil,
               let result = try? search.analyze(limits: SearchLimits(
                   depth: 0, movetimeMs: movetime, softNodes: 0, hardNodes: 0)) {
                // Capture the evaluation even when there is no best move:
                // checkmate and stalemate have no legal moves, but their
                // evaluation is exactly what the eval bar must show.
                score = result.score
                mate = result.mate
                if !result.bestMove.isEmpty {
                    bestUci = result.bestMove
                    bestSan = search.legalMovesDetailed()
                        .first(where: { $0.uci == result.bestMove })?.san
                }
            }
            // Snapshot into lets before crossing into the main-actor
            // closure: capturing the mutable locals is an error in Swift 6.
            let (u, s, sc, mt) = (bestUci, bestSan, score, mate)
            await MainActor.run {
                // The branch may have moved on; only apply to the same position.
                guard idx < exploration.count, exploration[idx].fen == fen else { return }
                exploration[idx].bestUci = u
                exploration[idx].bestSan = s
                exploration[idx].evalScore = sc
                exploration[idx].evalMate = mt
                updateClassification(at: idx)
            }
        }
    }

    /// Evaluate the position the explored line branches off from, so its
    /// first move can be classified. Reuses the game analysis when it covers
    /// the branch-off ply; otherwise searches the position once.
    private func ensureRootEval() {
        guard let root = explorationRoot, rootEval?.root != root, root < fens.count else { return }

        // The game analysis evaluates every position already: the assessment
        // at `root` carries the value of fens[root] from the mover's
        // perspective; the first explored mover is the opposite side.
        if let assessment = assessment(at: root) {
            rootEval = RootEval(root: root, score: Int32(-assessment.evalAfterCp), mate: 0, best: assessment.bestUci)
            updateClassification(at: 0)
            return
        }

        let fen = fens[root]
        let movetime = AnalysisSettings.movetimeMs
        Task.detached(priority: .userInitiated) {
            let search = makeAnalysisEngine()
            var score: Int32?
            var mate: Int32?
            var best: String?
            if (try? search.setFen(fen: fen)) != nil,
               let result = try? search.analyze(limits: SearchLimits(
                   depth: 0, movetimeMs: movetime, softNodes: 0, hardNodes: 0)) {
                // As above: a mated or stalemated root still has an evaluation.
                score = result.score
                mate = result.mate
                if !result.bestMove.isEmpty {
                    best = result.bestMove
                }
            }
            // Snapshot into lets before crossing into the main-actor
            // closure (see analyzeExploration).
            let (rootScore, rootMate, rootBest) = (score, mate, best)
            await MainActor.run {
                // Only apply while this root is still the active branch-off.
                guard explorationRoot == root, rootEval?.root != root,
                      let rootScore, let rootMate else { return }
                rootEval = RootEval(root: root, score: rootScore, mate: rootMate, best: rootBest)
                updateClassification(at: 0)
            }
        }
    }

    /// Classify the explored move at `index` once the evaluations of both
    /// neighbouring positions are known, using the same classification as
    /// real game moves.
    private func updateClassification(at index: Int) {
        guard index >= 0, index < exploration.count else { return }
        let before: (score: Int32, mate: Int32, best: String?)?
        if index == 0 {
            before = rootEval.map { ($0.score, $0.mate, $0.best) }
        } else {
            let prev = exploration[index - 1]
            if let score = prev.evalScore, let mate = prev.evalMate {
                before = (score, mate, prev.bestUci)
            } else {
                before = nil
            }
        }
        let step = exploration[index]
        guard let before,
              let afterScore = step.evalScore,
              let afterMate = step.evalMate else { return }
        exploration[index].classification = classifyExploredMove(
            beforeScore: before.score,
            beforeMate: before.mate,
            afterScore: afterScore,
            afterMate: afterMate,
            beforeBest: before.best,
            played: step.uci
        )
    }

    // MARK: End of game

    /// Present how the game ended the first time the final position is
    /// reached — by playback or by navigation. One dialog per visit, and the
    /// result is spoken once as well (silent when no voice is selected).
    private func maybeShowEndOfGameDialog() {
        guard !endDialogShown, !moves.isEmpty else { return }
        endDialogShown = true
        if let speech = Formatting.endOfGameSpeech(
            result: game.result,
            endReason: game.endReason,
            playerColor: game.color(of: profile.username)?.lowercased()
        ) {
            SpeechManager.shared.speak(speech)
        }
        guard let message = endOfGameMessage() else { return }
        endOfGameAlert = message
    }

    /// "<Player> wins by <reason>", "Stalemate", "Abandoned", or a draw
    /// description; nil when the record says nothing conclusive.
    private func endOfGameMessage() -> String? {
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
            guard let winner = winnerOfGame() else { return nil }
            return "\(winner) wins by \(endReasonPhrase(reason))"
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

    private func winnerOfGame() -> String? {
        switch game.result {
        case .whiteWin: return game.white
        case .blackWin: return game.black
        case .draw, .unknown: return nil
        }
    }

    private func endReasonPhrase(_ reason: String) -> String {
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

    /// Lazily compute the engine suggestion for the game's final position.
    private func analyzeEndPosition() {
        guard endBestUci == nil, !endBestLoading,
              let fen = fens.last, !moves.isEmpty else { return }
        endBestLoading = true
        let movetime = AnalysisSettings.movetimeMs
        Task.detached(priority: .userInitiated) {
            let search = makeAnalysisEngine()
            var bestUci: String?
            var bestSan: String?
            if (try? search.setFen(fen: fen)) != nil,
               let result = try? search.analyze(limits: SearchLimits(
                   depth: 0, movetimeMs: movetime, softNodes: 0, hardNodes: 0)),
               !result.bestMove.isEmpty {
                bestUci = result.bestMove
                bestSan = search.legalMovesDetailed()
                    .first(where: { $0.uci == result.bestMove })?.san
            }
            let (u, s) = (bestUci, bestSan)
            await MainActor.run {
                endBestLoading = false
                endBestUci = u
                endBestSan = s
            }
        }
    }

    private func handleTrainingTap(_ square: String) {
        let fen = trainingBoardFen ?? currentFen

        // Second tap on a legal target: commit the move. legalTargets hold
        // destination-only strings (the from-square already stripped),
        // possibly with a promotion suffix ("e8q"), so reattach them to the
        // from-square to rebuild the UCI move.
        if let selectedSquare,
           let target = legalTargets.first(where: { $0 == square || $0.hasPrefix(square) }) {
            let uci = selectedSquare + target
            submitUserMove(uci)
            return
        }

        // First tap: select a piece that has legal moves from this square.
        try? engine.setFen(fen: fen)
        let legal = engine.legalMovesDetailed()
        let fromSquareMoves = legal.filter { $0.uci.hasPrefix(square) }
        if fromSquareMoves.isEmpty {
            selectedSquare = nil
            legalTargets = []
            return
        }
        selectedSquare = square
        legalTargets = fromSquareMoves.map { String($0.uci.dropFirst(2)) }
    }

    private func submitUserMove(_ uci: String) {
        guard let session = training,
              let assessment = assessment(at: session.ply)
        else { return }

        // Legality is guaranteed by construction: the tapped target came from
        // the engine's legal-move list for this position. Promotions are
        // accepted in any spelling the engine offers (we list them all); the
        // comparison below ignores the promotion piece.
        let best = assessment.bestUci ?? ""
        let correct = !best.isEmpty && (uci == best || bestUciMatches(uci: uci, best: best))

        // Display the user's move in SAN. Resolve it on a fresh engine at
        // the training position rather than trusting the shared `engine`
        // instance: SwiftUI may have recreated this view value (and with it
        // a fresh engine sitting at the start position) between the two
        // taps, which used to leak raw UCI into the UI.
        let probe = ChessEngine()
        _ = try? probe.setFen(fen: trainingBoardFen ?? currentFen)
        let userSan = probe.legalMovesDetailed()
            .first(where: { String($0.uci.prefix(4)) == String(uci.prefix(4)) })?.san ?? uci
        training = TrainingSession(ply: session.ply, phase: .result(userMove: userSan, correct: correct))
        selectedSquare = nil
        legalTargets = []
        if correct {
            celebrate = true
        }
        speakResult(userSan: userSan, correct: correct, assessment: assessment)
    }

    /// Voice the response to a guess, when a voice is selected: a correct
    /// guess gets the congratulation and nothing else; a wrong guess adds
    /// what was played, the best move, and the explanation (SAN rendered as
    /// spoken chess, "Nf6" becomes "Knight to f6").
    private func speakResult(userSan: String, correct: Bool, assessment: MoveAssessment) {
        var text: String
        if correct {
            text = "Great Find."
            // The explanation says why the move is best; the engine now
            // computes one for best moves too.
            if let explanation = assessment.explanation {
                text += " " + SpeechText.convertingSAN(in: explanation)
            }
        } else {
            text = "Not quite. You played \(SpeechText.spokenForm(of: userSan))."
            // The explanation already names the best move and its reason; an
            // explicit "the best move was" sentence before it read twice.
            if let explanation = assessment.explanation {
                text += " " + SpeechText.convertingSAN(in: explanation)
            } else if let bestSan = assessment.bestSan {
                text += " The best move was \(SpeechText.spokenForm(of: bestSan))."
            }
        }
        SpeechManager.shared.speak(text)
    }

    /// Promotion moves differ only by the piece suffix; treat "e7e8q" and
    /// "e7e8r" as reaching the same target square pair.
    private func bestUciMatches(uci: String, best: String) -> Bool {
        guard uci.count >= 4, best.count >= 4 else { return false }
        return String(uci.prefix(4)) == String(best.prefix(4))
    }
}