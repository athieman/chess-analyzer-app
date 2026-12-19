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

// MARK: - Classification visuals

extension MoveClassification {
    /// Stable key matching the Rust `MoveClassification::as_str` values; used
    /// to index the analysis record's per-side count dictionaries.
    var key: String {
        switch self {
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
        .brilliant, .best, .excellent, .good, .inaccuracy, .mistake, .blunder,
    ]

    /// chess.com-like symbol shown next to the move.
    var symbol: String {
        switch self {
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
    /// up-arrow so it reads distinctly from "best".
    var boardMarkGlyph: String? {
        switch self {
        case .brilliant: return "!!"
        case .best: return "!"
        case .excellent: return "↑"
        case .good: return nil
        case .inaccuracy: return "?!"
        case .mistake: return "?"
        case .blunder: return "??"
        }
    }

    var label: String {
        switch self {
        case .brilliant: return "Brilliant"
        case .best: return "Best"
        case .excellent: return "Excellent"
        case .good: return "Good"
        case .inaccuracy: return "Inaccuracy"
        case .mistake: return "Mistake"
        case .blunder: return "Blunder"
        }
    }

    /// chess.com-inspired colour for the classification chip.
    var tint: Color {
        switch self {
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
            Text(compact
                 ? (classification.symbol.isEmpty ? classification.label.prefix(1).uppercased() : classification.symbol)
                 : [classification.symbol, classification.label]
                    .filter { !$0.isEmpty }
                    .joined(separator: " "))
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

/// Win/draw/loss chip for the profile's own games.
struct ResultBadge: View {
    let result: GameResult
    let profileColor: String? // "w"/"b"/nil — the profile's side

    private var outcome: (text: String, color: Color) {
        switch (result, profileColor) {
        case (.whiteWin, "w"), (.blackWin, "b"): return ("Win", .green)
        case (.blackWin, "w"), (.whiteWin, "b"): return ("Loss", .red)
        case (.draw, _): return ("Draw", .secondary)
        default: return (result.label, .secondary)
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

    static func dateLine(_ game: GameRecord) -> String {
        guard let end = game.endTime else { return game.timeControl ?? "" }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return [formatter.string(from: end), game.timeControl].compactMap { $0 }.joined(separator: " · ")
    }

    static func accuracyText(_ value: Double?) -> String {
        value.map { String(format: "%.1f%%", $0) } ?? "—"
    }
}

// MARK: - Evaluation bar

/// The vertical evaluation bar beside the board, chess.com style: the fill
/// grows from the side with the advantage. `whiteShare` is 0...1 (0.5 =
/// equal); mate-scale evaluations saturate at the ends.
struct EvalBar: View {
    let whiteShare: Double
    /// True when White sits at the bottom of the board (fill grows upward
    /// from the bottom); when false the bar is mirrored for a flipped board.
    var whiteAtBottom = true

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: whiteAtBottom ? .bottom : .top) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color(red: 0.12, green: 0.12, blue: 0.14))
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color(red: 0.96, green: 0.95, blue: 0.92))
                    .frame(height: max(0, min(1, whiteShare)) * geo.size.height)
                Rectangle()
                    .fill(Color.gray.opacity(0.55))
                    .frame(height: 1.5)
                    .position(x: geo.size.width / 2, y: geo.size.height / 2)
            }
        }
        .frame(width: 14)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.white.opacity(0.18), lineWidth: 1))
        .animation(.easeOut(duration: 0.25), value: whiteShare)
        .accessibilityHidden(true)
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