import SwiftUI

/// Play a game against the Hobbes engine. Strength presets trade thinking
/// time (and, on Casual, occasional random moves) for beatable play; the
/// clock is optional with three presets.
struct PlayView: View {
    @EnvironmentObject private var model: AppModel

    /// Opponent strength: thinking time plus a blunder chance on Casual.
    private enum Strength: String, CaseIterable, Identifiable {
        case casual = "Casual"
        case club = "Club"
        case strong = "Strong"
        var id: String { rawValue }

        var movetimeMs: UInt64 {
            switch self {
            case .casual: return 300
            case .club: return 1500
            case .strong: return 4000
            }
        }

        /// Chance of playing a random legal move instead of the best one.
        var blunderChance: Double {
            switch self {
            case .casual: return 0.35
            case .club: return 0.05
            case .strong: return 0
            }
        }
    }

    /// Clock presets in (initial seconds, increment) form; nil = no clock.
    private struct ClockPreset: Identifiable, Hashable {
        let id: String
        let label: String
        let seconds: Double?
        let increment: Double
    }
    private let clockPresets: [ClockPreset] = [
        ClockPreset(id: "none", label: "No clock", seconds: nil, increment: 0),
        ClockPreset(id: "3+2", label: "3 + 2", seconds: 180, increment: 2),
        ClockPreset(id: "5+0", label: "5 + 0", seconds: 300, increment: 0),
        ClockPreset(id: "10+0", label: "10 + 0", seconds: 600, increment: 0),
    ]

    // Position tracking: one engine holds the game so far; searches run on
    // separate detached engines so the UI never blocks.
    @State private var engine = ChessEngine()
    @State private var historyFens: [String] = [Fen.startpos]
    @State private var playerColor = "w"
    @State private var strength: Strength = .club
    @State private var clockPreset: ClockPreset = ClockPreset(id: "5+0", label: "5 + 0", seconds: 300, increment: 0)
    @State private var timeLeft: [String: Double] = ["w": 300, "b": 300]
    @State private var thinking = false
    @State private var engineTask: Task<Void, Never>? = nil
    @State private var outcome: GameOutcome? = nil
    @State private var showSetup = true
    @State private var selectedSquare: String? = nil
    @State private var legalTargets: [String] = []

    private var fen: String { historyFens.last ?? Fen.startpos }
    private var sideToMove: String { Fen.sideToMove(fen) }
    private var playerTurn: Bool { sideToMove == playerColor && outcome == nil && !thinking }

    var body: some View {
        VStack(spacing: 10) {
            statusBar
            BoardView(
                fen: fen,
                flipped: playerColor == "b",
                selectedSquare: selectedSquare,
                legalTargets: legalTargets,
                interactive: playerTurn,
                onSquareTap: handleTap,
                onSquareDrag: handleDrag)
                .aspectRatio(1, contentMode: .fit)
            controls
        }
        .padding()
        .navigationTitle("Play vs Hobbes")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showSetup) { setupSheet }
        .alert(outcomeTitle, isPresented: Binding(
            get: { outcome != nil },
            set: { if !$0 { /* the result stays until a new game */ } }
        )) {
            Button("New game") { newGame() }
            Button("Close", role: .cancel) { }
        }
        .onAppear { newGame() }
        // Clock tick: half-second resolution; flagfall loses.
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard outcome == nil, !showSetup, clockPreset.seconds != nil else { continue }
                let side = sideToMove
                timeLeft[side, default: 0] -= 0.5
                if timeLeft[side]! <= 0 {
                    timeLeft[side] = 0
                    outcome = side == "w" ? .blackWins : .whiteWins
                }
            }
        }
    }

    // MARK: Status & controls

    private var outcomeTitle: String {
        guard let outcome else { return "" }
        switch outcome {
        case .whiteWins: return playerColor == "w" ? "You win! 🎉" : "Hobbes wins"
        case .blackWins: return playerColor == "b" ? "You win! 🎉" : "Hobbes wins"
        case .draw: return "Draw"
        case .ongoing: return ""
        @unknown default: return ""
        }
    }

    private var statusBar: some View {
        HStack {
            if outcome != nil {
                Label(outcomeTitle, systemImage: "flag.checkered")
                    .font(.subheadline.weight(.semibold))
            } else if thinking {
                ProgressView().controlSize(.small)
                Text("Hobbes is thinking…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                Text("Your move")
                    .font(.subheadline.weight(.semibold))
            }
            Spacer()
            if clockPreset.seconds != nil {
                clockLabel(playerColor)
                Text(" · ")
                clockLabel(playerColor == "w" ? "b" : "w")
                    .foregroundStyle(.secondary)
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
            Button("New game") { showSetup = true }
            Spacer()
            Text(strength.rawValue)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .font(.subheadline)
    }

    // MARK: Setup

    private var setupSheet: some View {
        VStack(spacing: 18) {
            Text("New game")
                .font(.headline)
            Picker("Your color", selection: $playerColor) {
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

            Picker("Clock", selection: $clockPreset) {
                ForEach(clockPresets) { preset in
                    Text(preset.label).tag(preset)
                }
            }
            .pickerStyle(.menu)

            Button("Start game") {
                showSetup = false
                newGame()
            }
            .buttonStyle(.borderedProminent)
        }
        .padding()
        .presentationDetents([.height(300)])
    }

    // MARK: Game flow

    private func newGame() {
        engineTask?.cancel()
        engineTask = nil
        engine = ChessEngine()
        try? engine.setFen(fen: Fen.startpos)
        historyFens = [Fen.startpos]
        outcome = nil
        thinking = false
        selectedSquare = nil
        legalTargets = []
        let seconds = clockPreset.seconds ?? 0
        timeLeft = ["w": seconds, "b": seconds]
        if playerColor == "b" {
            // Engine (White) moves first.
            scheduleEngineMove()
        }
    }

    private func resign() {
        outcome = playerColor == "w" ? .blackWins : .whiteWins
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
        outcome = nil
        selectedSquare = nil
        legalTargets = []
        syncEngine()
        // Defensive: if the landing position is not the player's turn (e.g.
        // undoing before Black's first reply), let the engine play on.
        if sideToMove != playerColor, outcome == nil { scheduleEngineMove() }
    }

    private func syncEngine() {
        engine = ChessEngine()
        try? engine.setFen(fen: fen)
    }

    private func checkOutcome() {
        let result = gameOutcome(fen: fen)
        if result != .ongoing {
            outcome = result
            engineTask?.cancel()
        }
    }

    private func finishPlayerMove(_ uci: String) {
        try? engine.makeMove(uci: uci)
        historyFens.append(engine.getFen())
        // Increment the mover's clock.
        if clockPreset.increment > 0 {
            timeLeft[playerColor, default: 0] += clockPreset.increment
        }
        selectedSquare = nil
        legalTargets = []
        checkOutcome()
        if outcome == nil, sideToMove != playerColor {
            scheduleEngineMove()
        }
    }

    // MARK: Engine opponent

    private func scheduleEngineMove() {
        guard outcome == nil, !thinking else { return }
        thinking = true
        let positionFen = fen
        let mover = sideToMove
        let movetime = strength.movetimeMs
        let blunderChance = strength.blunderChance
        engineTask = Task {
            let uci: String? = await Task.detached(priority: .userInitiated) {
                let search = ChessEngine()
                try? search.setFen(fen: positionFen)
                search.setThreads(threads: UInt32(min(4, max(2, ProcessInfo.processInfo.activeProcessorCount))))
                search.setHash(megabytes: 16)
                guard let result = try? search.analyze(limits: SearchLimits(
                    depth: 0, movetimeMs: movetime, softNodes: 0, hardNodes: 0)),
                    !result.bestMove.isEmpty else { return nil }
                // Casual/Club occasionally play a random legal move instead.
                if blunderChance > 0, Double.random(in: 0...1) < blunderChance {
                    let alternatives = search.legalMovesDetailed().map(\.uci).filter { $0 != result.bestMove }
                    if let pick = alternatives.randomElement() { return pick }
                }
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
                try? engine.setFen(fen: positionFen)
                try? engine.makeMove(uci: uci)
                historyFens.append(engine.getFen())
                if clockPreset.increment > 0 {
                    timeLeft[mover, default: 0] += clockPreset.increment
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
            let moves = engine.legalMovesDetailed().filter { $0.uci.hasPrefix(square) }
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
        guard let chosen = engine.legalMovesDetailed().first(where: { $0.uci.hasPrefix(prefix) }) else { return }
        // Promotions: default to queen unless the target square list shows
        // another piece (a tap on the piece letter is out of scope here).
        finishPlayerMove(chosen.uci)
    }
}
