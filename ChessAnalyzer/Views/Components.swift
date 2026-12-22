import SwiftUI

// MARK: - Theme

/// The app's dark theme. The app always presents in dark mode; these are the
/// brand colours drawn from the app icon (deep board green + capture gold).
enum Theme {
    /// Primary accent (buttons, selection, progress) — icon green, lightened
    /// for legibility on dark backgrounds.
    static let accent = Color(red: 0.28, green: 0.71, blue: 0.52)

    /// Secondary accent for highlights — the icon's capture spark.
    static let gold = Color(red: 0.98, green: 0.82, blue: 0.42)

    /// Card/panel background used instead of raw system greys.
    static let panel = Color.white.opacity(0.06)
}

// MARK: - Startup loading

/// The loading screen shown while the profile index is read at launch
/// (AppModel.load()). Games load lazily per account when its page opens,
/// so this finishes in a frame or two.
struct StartupLoadingView: View {
    var body: some View {
        VStack(spacing: 14) {
            ProgressView()
                .controlSize(.large)
                .tint(Theme.accent)
            Text("Loading your games…")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Classification visuals

extension MoveClassification {
    /// Stable key matching the Rust `MoveClassification::as_str` values; used
    /// to index the analysis record's per-side count dictionaries.
    var key: String {
        switch self {
        case .book: return "book"
        case .brilliant: return "brilliant"
        case .best: return "best"
        case .excellent: return "excellent"
        case .good: return "good"
        case .inaccuracy: return "inaccuracy"
        case .mistake: return "mistake"
        case .blunder: return "blunder"
        }
    }

    /// UniFFI-generated enums don't get CaseIterable; list them explicitly.
    static let all: [MoveClassification] = [
        .book, .brilliant, .best, .excellent, .good, .inaccuracy, .mistake, .blunder,
    ]

    /// chess.com-like symbol shown next to the move. Book moves get no
    /// symbol; the compact chip falls back to the label's first letter.
    var symbol: String {
        switch self {
        case .book: return ""
        case .brilliant: return "!!"
        case .best: return "!"
        case .excellent: return "!"
        case .good: return ""
        case .inaccuracy: return "?!"
        case .mistake: return "?"
        case .blunder: return "??"
        }
    }

    /// Badge glyph drawn on the board corner of the moved piece, chess.com
    /// style. "Good" moves get no badge (like chess.com); excellent uses an
    /// up-arrow so it reads distinctly from "best". Book moves carry an icon
    /// instead (see `boardMarkIcon`).
    var boardMarkGlyph: String? {
        switch self {
        case .book: return nil // book uses an icon badge (boardMarkIcon)
        case .brilliant: return "!!"
        case .best: return "!"
        case .excellent: return "↑"
        case .good: return nil
        case .inaccuracy: return "?!"
        case .mistake: return "?"
        case .blunder: return "??"
        }
    }

    /// SF Symbol drawn on the board corner of a book move, marking the
    /// destination square as opening theory. nil for every other
    /// classification, which use text glyphs.
    var boardMarkIcon: String? {
        switch self {
        case .book: return "book.fill"
        default: return nil
        }
    }

    var label: String {
        switch self {
        case .book: return "Book"
        case .brilliant: return "Brilliant"
        case .best: return "Best"
        case .excellent: return "Excellent"
        case .good: return "Good"
        case .inaccuracy: return "Inaccuracy"
        case .mistake: return "Mistake"
        case .blunder: return "Blunder"
        }
    }

    /// SF Symbol icon for classifications whose text symbol would be empty
    /// or ambiguous (book, good); nil for the rest, which keep their
    /// punctuation symbols.
    var icon: String? {
        switch self {
        case .book: return "book.fill"
        case .good: return "checkmark"
        default: return nil
        }
    }

    /// chess.com-inspired colour for the classification chip.
    var tint: Color {
        switch self {
        case .book: return Color(red: 0.55, green: 0.58, blue: 0.62)
        case .brilliant: return Color(red: 0.16, green: 0.67, blue: 0.55)
        case .best: return Color(red: 0.30, green: 0.69, blue: 0.31)
        case .excellent: return Color(red: 0.55, green: 0.78, blue: 0.29)
        case .good: return Color(red: 0.45, green: 0.62, blue: 0.80)
        case .inaccuracy: return Color(red: 0.95, green: 0.77, blue: 0.06)
        case .mistake: return Color(red: 0.94, green: 0.55, blue: 0.14)
        case .blunder: return Color(red: 0.87, green: 0.20, blue: 0.20)
        }
    }
}

/// Coloured chip showing a move's classification (symbol + label).
struct ClassificationChip: View {
    let classification: MoveClassification?
    var compact = false

    var body: some View {
        if let classification {
            Group {
                if let icon = classification.icon {
                    // Icon classifications (book, good) lead with the symbol.
                    HStack(spacing: 3) {
                        Image(systemName: icon)
                            .font(.caption2.weight(.bold))
                        if !compact {
                            Text(classification.label)
                        }
                    }
                } else {
                    Text(compact
                         ? (classification.symbol.isEmpty ? classification.label.prefix(1).uppercased() : classification.symbol)
                         : [classification.symbol, classification.label]
                            .filter { !$0.isEmpty }
                            .joined(separator: " "))
                }
            }
            .font(.caption.bold())
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(classification.tint.opacity(0.18), in: Capsule())
            .foregroundStyle(classification.tint)
        } else {
            Text("—")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
        }
    }
}

/// Win/draw/loss chip for the profile's own games; when the game record
/// knows why it ended, the chip shows the reason instead (same colours).
struct ResultBadge: View {
    let game: GameRecord
    let profileColor: String? // "w"/"b"/nil — the profile's side

    private var outcome: (text: String, color: Color) {
        let reason = Formatting.badgeReason(game)
        switch (game.result, profileColor) {
        case (.whiteWin, "w"), (.blackWin, "b"): return (reason ?? "Win", .green)
        case (.blackWin, "w"), (.whiteWin, "b"): return (reason ?? "Loss", .red)
        case (.draw, _): return (reason ?? "Draw", .secondary)
        default: return (reason ?? game.result.label, .secondary)
        }
    }

    var body: some View {
        Text(outcome.text)
            .font(.caption.bold())
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(outcome.color.opacity(0.15), in: Capsule())
            .foregroundStyle(outcome.color)
    }
}

// MARK: - Formatting

enum Formatting {
    static func playerLine(_ game: GameRecord, profile: PlayerProfile) -> String {
        let white = game.whiteRating.map { "\(game.white) (\($0))" } ?? game.white
        let black = game.blackRating.map { "\(game.black) (\($0))" } ?? game.black
        return "\(white) vs \(black)"
    }

    /// DateFormatter creation is expensive; one shared instance per process.
    /// A list row used to build its own on every render — hundreds per
    /// re-render once a month is expanded on a large account.
    private static let rowDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    static func dateLine(_ game: GameRecord) -> String {
        guard let end = game.endTime else { return game.timeControl ?? "" }
        return [rowDateFormatter.string(from: end), game.timeControl].compactMap { $0 }.joined(separator: " · ")
    }

    static func accuracyText(_ value: Double?) -> String {
        value.map { String(format: "%.1f%%", $0) } ?? "—"
    }

    // MARK: End-of-game reasons

    private static func winnerName(_ game: GameRecord) -> String? {
        switch game.result {
        case .whiteWin: return game.white
        case .blackWin: return game.black
        default: return nil
        }
    }

    private static func loserName(_ game: GameRecord) -> String? {
        switch game.result {
        case .whiteWin: return game.black
        case .blackWin: return game.white
        default: return nil
        }
    }

    /// Short reason for result chips (list rows).
    static func badgeReason(_ game: GameRecord) -> String? {
        switch game.endReason {
        case "checkmate": return "Checkmate"
        case "resigned": return "Resignation"
        case "timeout": return "Timeout"
        case "abandoned": return "Abandoned"
        case "aborted": return "Aborted"
        case "stalemate": return "Stalemate"
        case "agreement": return "Agreement"
        case "repetition": return "Repetition"
        case "insufficientMaterial": return "Insufficient"
        case "fiftyMoves": return "50-move"
        case "timeVsInsufficient": return "Time draw"
        case "bughousePartnerDraw": return "Partner draw"
        case "kingOfTheHill": return "King of Hill"
        case "threeCheck": return "3-check"
        case "cheat": return "Forfeit"
        default: return nil
        }
    }

    /// The result as the player hears it when the game ends: "You win by
    /// resignation.", "Stalemate.", and so on. Nil when there is no result
    /// to announce (voided games) or the player's side is unknown.
    static func endOfGameSpeech(result: GameResult, endReason: String?, playerColor: String?) -> String? {
        let outcome: String?
        switch result {
        case .whiteWin: outcome = playerColor == "w" ? "win" : "lose"
        case .blackWin: outcome = playerColor == "b" ? "win" : "lose"
        case .draw, .unknown: outcome = nil
        }
        switch endReason {
        case "stalemate": return "Stalemate."
        // The stored key is "agreement": both services normalize the
        // platforms' "agreed"/"agreement" values to it. (This switch used
        // to say "agreed", which never matched and left agreement draws
        // unsaid — caught by EndOfGameTests.)
        case "agreement": return "Draw by agreement."
        case "repetition": return "Draw by repetition."
        case "insufficientMaterial": return "Draw — insufficient material."
        case "fiftyMoves": return "Draw by the 50-move rule."
        case "timeVsInsufficient": return "Draw — time vs insufficient material."
        case "bughousePartnerDraw": return "Draw — bughouse partner draw."
        case let reason?:
            guard let outcome else { return nil }
            let by: String
            switch reason {
            case "checkmate": by = "checkmate"
            case "resigned": by = "resignation"
            case "timeout": by = "timeout"
            case "abandoned": by = "abandonment"
            case "kingOfTheHill": by = "King of the Hill"
            case "threeCheck": by = "three-check"
            default: return nil
            }
            return outcome == "win" ? "You win by \(by)." : "You lose by \(by)."
        case nil:
            // Records stored before end reasons existed: still announce it.
            guard let outcome else { return "Draw." }
            return outcome == "win" ? "You win." : "You lose."
        }
    }

    /// Full sentence for end-of-game text, e.g. "seeduser resigned",
    /// "attacker won on time", "Draw — stalemate".
    static func endDescription(_ game: GameRecord) -> String? {
        guard let reason = game.endReason else { return nil }
        let winner = winnerName(game)
        let loser = loserName(game)
        switch reason {
        case "checkmate": return "Checkmate"
        case "resigned": return loser.map { "\($0) resigned" } ?? "Resignation"
        case "timeout": return winner.map { "\($0) won on time" } ?? "Timeout"
        case "abandoned": return loser.map { "\($0) abandoned the game" } ?? "Abandoned"
        // A voided game has no winner or loser; the moves stand but no result was recorded.
        case "aborted": return "Game aborted — no result"
        case "stalemate": return "Draw — stalemate"
        case "agreement": return "Draw by agreement"
        case "repetition": return "Draw by repetition"
        case "insufficientMaterial": return "Draw — insufficient material"
        case "fiftyMoves": return "Draw — 50-move rule"
        case "timeVsInsufficient": return "Draw — time vs insufficient material"
        case "bughousePartnerDraw": return "Draw — bughouse partner"
        case "kingOfTheHill": return winner.map { "\($0) won — King of the Hill" } ?? "King of the Hill"
        case "threeCheck": return winner.map { "\($0) won — three-check" } ?? "Three-check"
        case "cheat": return winner.map { "\($0) won — the opponent cheated" } ?? "Opponent cheated"
        default: return nil
        }
    }
}

// MARK: - Captured pieces

/// A side's captured pieces as small glyphs (each on a faint disc so black
/// pieces read against the dark background) plus the "+N" material chip
/// shown when `ahead` is positive. Shared by the game review and the
/// play-vs-engine screen; the data comes from CaptureSummarizer.
struct CaptureChips: View {
    let pieces: [Character]
    /// Material advantage in pawns; the chip shows only when > 0.
    let ahead: Int

    /// Chip diameter in points; consecutive same-type chips overlap by
    /// half of it, so pawn stacks (the common case) stay compact.
    private static let chipSize: CGFloat = 17

    /// Pieces grouped by type — pawns first, then rising value — so
    /// identical pieces sit adjacently and can overlap. Stable within a
    /// type: capture order is preserved.
    private var grouped: [Character] {
        func rank(_ piece: Character) -> Int {
            switch Character(piece.lowercased()) {
            case "p": return 0
            case "n": return 1
            case "b": return 2
            case "r": return 3
            default: return 4    // queen
            }
        }
        return pieces.enumerated()
            .sorted {
                let ra = rank($0.element), rb = rank($1.element)
                return ra != rb ? ra < rb : $0.offset < $1.offset
            }
            .map(\.element)
    }

    var body: some View {
        if !pieces.isEmpty || ahead > 0 {
            let grouped = grouped
            HStack(spacing: 2) {
                ForEach(Array(grouped.enumerated()), id: \.offset) { index, piece in
                    ZStack {
                        // The chip follows the piece: black pieces (dark
                        // bodies) get a near-white background so they read
                        // against the dark UI; white pieces keep the subtle
                        // dark chip, on which a white background would erase
                        // them.
                        Circle()
                            .fill(piece.isUppercase
                                  ? Color.white.opacity(0.16)
                                  : Color.white.opacity(0.95))
                        ChessPieceShape(piece: piece)
                            .padding(2)
                    }
                    .frame(width: Self.chipSize, height: Self.chipSize)
                    // Same type as the chip before it: pull it halfway
                    // over, stacking instead of stretching the row. Later
                    // chips draw on top, so each shows its left half.
                    .padding(.leading,
                             index > 0 && grouped[index - 1] == piece
                                 ? -Self.chipSize / 2
                                 : 0)
                }
                if ahead > 0 {
                    Text("+\(ahead)")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Theme.accent)
                        .padding(.leading, 2)
                }
            }
        }
    }
}

// MARK: - Evaluation bar

/// The vertical evaluation bar beside the board, chess.com style: the fill
/// grows from the side with the advantage. `whiteShare` is 0...1 (0.5 =
/// equal); mate-scale evaluations saturate at the ends. The centered
/// percentage and the end score are from the PLAYER's perspective
/// (`playerIsWhite`): the percentage is the player's win chance, and the
/// score is signed and placed from the player's side of the board.
struct EvalBar: View {
    let whiteShare: Double
    /// Evaluation in centipawns from White's perspective.
    let evalCp: Int
    /// Moves until mate when a forced mate is on the board; the label then
    /// reads "M3" instead of a bare "M".
    var mateIn: Int? = nil
    /// True when White sits at the bottom of the board (fill grows upward
    /// from the bottom); when false the bar is mirrored for a flipped board.
    var whiteAtBottom = true
    /// Whose perspective the labels use. Defaults to White for callers that
    /// do not track a player side.
    var playerIsWhite = true

    private static let light = Color(red: 0.96, green: 0.95, blue: 0.92)
    private static let dark = Color(red: 0.12, green: 0.12, blue: 0.14)

    /// The player's win chance: White's share mirrored for a Black player.
    private var playerShare: Double {
        playerIsWhite ? whiteShare : 1 - whiteShare
    }

    private var playerPercentText: String { "\(Int((playerShare * 100).rounded()))%" }

    /// The evaluation in the player's frame: the same pawns, signed for the
    /// player's side of the board.
    private var playerEvalCp: Int {
        playerIsWhite ? evalCp : -evalCp
    }

    /// The player's end of the bar: bottom when the player's color sits at
    /// the bottom, top otherwise.
    private var playerAtTop: Bool {
        playerIsWhite != whiteAtBottom
    }

    /// Score label at the player's winning end: pawns with the player's
    /// sign, or "M" for mate; nil when the position is essentially equal.
    private var scoreLabel: String? {
        if let mateIn { return "M\(mateIn)" }
        if abs(evalCp) >= 8000 { return "M" }
        if abs(playerEvalCp) < 30 { return nil }
        let pawns = Double(playerEvalCp) / 100.0
        let sign = pawns > 0 ? "+" : "−"
        return "\(sign)\(String(format: "%.1f", abs(pawns)))"
    }

    /// Readable text color for a label sitting at the top or bottom end of
    /// the bar, given which side the fill grows from.
    private func endTextColor(atTop: Bool) -> Color {
        let onDark = atTop ? whiteAtBottom : !whiteAtBottom
        return onDark ? .white : .black
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: whiteAtBottom ? .bottom : .top) {
                RoundedRectangle(cornerRadius: 5)
                    .fill(Self.dark)
                RoundedRectangle(cornerRadius: 5)
                    .fill(Self.light)
                    .frame(height: max(0, min(1, whiteShare)) * geo.size.height)

                // The player's win percentage, centered; readable on either
                // fill (the dominant color always covers the middle).
                percentText
                    .position(x: geo.size.width / 2, y: geo.size.height / 2)

                // Evaluation score at the winning side's end: the player's
                // end when the player is ahead, the opponent's otherwise —
                // following the board orientation, not a hardcoded top.
                if let label = scoreLabel {
                    let labelAtTop = (playerEvalCp > 0) == playerAtTop
                    VStack(spacing: 0) {
                        if labelAtTop {
                            scoreText(label, atTop: true)
                            Spacer()
                        } else {
                            Spacer()
                            scoreText(label, atTop: false)
                        }
                    }
                    .padding(.horizontal, 1)
                }
            }
        }
        .frame(width: 30)
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.white.opacity(0.18), lineWidth: 1))
        .animation(.easeOut(duration: 0.25), value: whiteShare)
        .animation(.easeOut(duration: 0.25), value: evalCp)
        .accessibilityLabel("Evaluation: \(playerPercentText) for \(playerIsWhite ? "White" : "Black")")
    }

    private var percentText: some View {
        // White glyphs with a thin dark outline: readable on the light fill,
        // the dark fill, and near 50% where the digits straddle the boundary
        // (a flip-on-majority color used to turn white-on-white there).
        Text(playerPercentText)
            .font(.system(size: 10, weight: .bold))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .foregroundStyle(.white)
            .shadow(color: .black, radius: 0, x: 0.75, y: 0)
            .shadow(color: .black, radius: 0, x: -0.75, y: 0)
            .shadow(color: .black, radius: 0, x: 0, y: 0.75)
            .shadow(color: .black, radius: 0, x: 0, y: -0.75)
    }

    private func scoreText(_ label: String, atTop: Bool) -> some View {
        let color = endTextColor(atTop: atTop)
        let shadow: Color = color == .white ? .black : .white
        return Text(label)
            .font(.system(size: 9, weight: .bold))
            .monospacedDigit()
            // The 30pt bar is barely wider than "+12.3": never wrap onto
            // two lines, shrink slightly instead of overflowing the clip.
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .minimumScaleFactor(0.7)
            .foregroundStyle(color)
            .shadow(color: shadow.opacity(0.6), radius: 1)
            .padding(atTop ? .top : .bottom, 7)
    }
}

// MARK: - Board helpers

enum BoardRendering {
    /// Square colour for a board square like "e4".
    static func isLightSquare(_ square: String) -> Bool {
        guard let file = square.first, let rank = square.last,
              let fileNumber = file.asciiValue, let rankNumber = Int(String(rank)) else { return false }
        return (Int(fileNumber) + rankNumber) % 2 == 0
    }
}