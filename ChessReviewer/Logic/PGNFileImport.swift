import Foundation

/// Parsing PGN files picked from Files into stored game records. Pure and
/// testable: the file reading and store writing live in AppModel.
enum PGNFileImport {
    /// Split a multi-game PGN document into per-game text blocks. A new
    /// game starts at a tag section (`[Key "Value"]`) that follows move
    /// text; leading tag sections belong to the first game.
    static func splitGames(_ text: String) -> [String] {
        var blocks: [String] = []
        var current: [String] = []
        var sawMoves = false
        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("["), sawMoves {
                blocks.append(current.joined(separator: "\n"))
                current = []
                sawMoves = false
            }
            current.append(line)
            // Move text: any non-tag, non-blank line after the first tag.
            if !trimmed.hasPrefix("["), !trimmed.isEmpty, current.count > 1 {
                sawMoves = true
            }
        }
        if !current.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            blocks.append(current.joined(separator: "\n"))
        }
        return blocks.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// Build records from one PGN file's text. Ids are stable across
    /// re-imports (content hash), so importing the same file twice replaces
    /// rather than duplicates.
    static func records(fromText text: String, sourceName: String) -> [GameRecord] {
        var records: [GameRecord] = []
        for (index, block) in splitGames(text).enumerated() {
            let parsed = parsePgn(text: block)
            guard !parsed.moves.isEmpty else { continue }
            let headers = parsed.headers
            let id = "\(slug(sourceName))#\(index)#\(stableHash(block))"
            records.append(GameRecord(
                id: id,
                platform: .imported,
                url: nil,
                white: headers["White"] ?? "White",
                black: headers["Black"] ?? "Black",
                result: result(fromResultHeader: headers["Result"]),
                timeControl: headers["TimeControl"],
                endTime: date(fromHeaders: headers),
                startFen: headers["FEN"],
                pgnMoves: parsed.moves,
                endReason: endReason(fromResultHeader: headers["Result"]))
            )
        }
        return records
    }

    // MARK: Header mapping

    static func result(fromResultHeader value: String?) -> GameResult {
        switch value?.trimmingCharacters(in: .whitespaces) {
        case "1-0": return .whiteWin
        case "0-1": return .blackWin
        case "1/2-1/2": return .draw
        default: return .unknown
        }
    }

    static func endReason(fromResultHeader value: String?) -> String? {
        switch value?.trimmingCharacters(in: .whitespaces) {
        case "1-0", "0-1": return nil // the result header alone doesn't say how
        default: return nil
        }
    }

    /// "UTCDate"/"UTCTime" ("2024.03.01"/"12:33:21") or a combined
    /// "Date" header ("2024.03.01"), best effort; nil when absent.
    static func date(fromHeaders headers: [String: String]) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        if let day = headers["UTCDate"], let clock = headers["UTCTime"] {
            f.dateFormat = "yyyy.MM.dd HH:mm:ss"
            return f.date(from: "\(day) \(clock)")
        }
        if let day = headers["UTCDate"] ?? headers["Date"] {
            f.dateFormat = "yyyy.MM.dd"
            return f.date(from: day)
        }
        return nil
    }

    /// Filesystem-safe prefix for the source name.
    static func slug(_ name: String) -> String {
        String(name.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" })
    }

    /// Stable 64-bit FNV-1a hash (Swift's Hasher is seeded per process and
    /// must not leak into stored ids).
    static func stableHash(_ text: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return String(hash, radix: 16)
    }
}