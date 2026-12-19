import Foundation

/// A parsed PGN: headers plus the main-line moves in SAN.
public struct PGNDocument: Equatable, Sendable {
    public var headers: [String: String]
    /// Main-line SAN tokens (no move numbers, comments, variations, or NAGs).
    /// Check/mate suffixes are preserved.
    public var moves: [String]

    public init(headers: [String: String] = [:], moves: [String] = []) {
        self.headers = headers
        self.moves = moves
    }
}

/// Minimal, defensive PGN reader for the games served by Lichess and
/// chess.com: headers, main-line moves, and nothing else. Comments (including
/// chess.com's `[%eval ...]` annotations), variations, NAGs, and move numbers
/// are stripped; malformed input yields whatever was parsed up to the problem
/// rather than trapping.
public enum PGN {
    public static func parse(_ text: String) -> PGNDocument {
        var headers: [String: String] = [:]
        var moveText = ""
        var inMoves = false

        // Headers: lines like [White "alice"]. Move text starts after them.
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if !inMoves {
                if line.hasPrefix("[") && line.hasSuffix("]") {
                    if let (key, value) = parseHeaderLine(line) {
                        headers[key] = value
                    }
                    continue
                }
                if !line.isEmpty {
                    inMoves = true
                } else {
                    continue
                }
            }
            if inMoves {
                moveText += line + " "
            }
        }

        return PGNDocument(headers: headers, moves: extractMoves(from: moveText))
    }

    private static func parseHeaderLine(_ line: String) -> (String, String)? {
        // [Key "Value"]
        guard line.hasPrefix("[") else { return nil }
        var content = line.dropFirst()
        if content.hasSuffix("]") {
            content = content.dropLast()
        }
        guard let space = content.firstIndex(of: " ") else { return nil }
        let key = String(content[content.startIndex..<space])
        var value = String(content[content.index(after: space)...]).trimmingCharacters(in: .whitespaces)
        if value.hasPrefix("\""), value.hasSuffix("\""), value.count >= 2 {
            value = String(value.dropFirst().dropLast())
        }
        guard !key.isEmpty else { return nil }
        return (key, value)
    }

    /// Strip comments, variations, NAGs, move numbers, and results; keep SAN
    /// tokens in order. Handles parenthesised promotions (e8(Q) -> e8=Q).
    static func extractMoves(from text: String) -> [String] {
        var out: [String] = []
        var i = text.startIndex
        let end = text.endIndex

        func peek() -> Character? { i < end ? text[i] : nil }

        while i < end {
            let c = text[i]

            // Comments { ... } (possibly nested, possibly multi-line — we work
            // on a joined string so only brace matching matters).
            if c == "{" {
                var depth = 1
                i = text.index(after: i)
                while i < end, depth > 0 {
                    if text[i] == "{" { depth += 1 }
                    if text[i] == "}" { depth -= 1 }
                    i = text.index(after: i)
                }
                continue
            }

            // Variations ( ... ) — skip the entire variation.
            if c == "(" {
                var depth = 1
                i = text.index(after: i)
                while i < end, depth > 0 {
                    if text[i] == "(" { depth += 1 }
                    if text[i] == ")" { depth -= 1 }
                    i = text.index(after: i)
                }
                continue
            }

            // NAGs $n and semicolon comments ; ...
            if c == "$" {
                i = text.index(after: i)
                while i < end, text[i].isNumber { i = text.index(after: i) }
                continue
            }
            if c == ";" {
                while i < end, text[i] != "\n" { i = text.index(after: i) }
                continue
            }

            // Results and special tokens.
            if c == "-" || c == "/" || c == "*" {
                // "1-0", "0-1", "1/2-1/2", "*"
                if c == "*" {
                    i = text.index(after: i)
                    continue
                }
                // Could be a move number dash or a result; results appear as
                // standalone tokens. Detect by lookahead.
                if let token = resultToken(at: i, in: text) {
                    i = token
                    continue
                }
            }

            // Whitespace.
            if c.isWhitespace {
                i = text.index(after: i)
                continue
            }

            // Move number: "12." or "12..."
            if c.isNumber {
                // Could be a move number or a pawn move file rank like... pawn
                // moves never start with a digit, and ranks never lead a token,
                // so a leading digit run followed by '.' is a move number.
                var j = i
                while j < end, text[j].isNumber { j = text.index(after: j) }
                if j < end, text[j] == "." {
                    i = text.index(after: j) // consume the dot(s)
                    while i < end, text[i] == "." { i = text.index(after: i) }
                    continue
                }
                // Otherwise fall through to token reading (defensive).
            }

            // SAN token: read until whitespace or a structural character.
            let tokenStart = i
            while i < end {
                let ch = text[i]
                if ch.isWhitespace || ch == "{" || ch == "(" || ch == ")" || ch == ";" || ch == "$" {
                    break
                }
                i = text.index(after: i)
            }
            var token = String(text[tokenStart..<i])
            if token.isEmpty {
                i = text.index(after: i)
                continue
            }

            // Game results are not moves.
            if token == "1-0" || token == "0-1" || token == "1/2-1/2" {
                continue
            }

            // Strip trailing punctuation annotations (?, !, and combinations);
            // + and # are kept because they are part of SAN.
            while let last = token.last, last == "?" || last == "!" {
                token.removeLast()
                if token.isEmpty { break }
            }
            if token.isEmpty { continue }

            // Parenthesised promotion: e8(Q)
            if i < end, text[i] == "(", token.last.map({ $0.isLetter || $0.isNumber }) == true {
                var j = text.index(after: i)
                var piece = ""
                while j < end, text[j] != ")" {
                    piece.append(text[j])
                    j = text.index(after: j)
                }
                if j < end {
                    i = text.index(after: j)
                    token += "=" + piece
                }
            }

            out.append(token)
        }

        return out
    }

    /// If a result token ("1-0", "0-1", "1/2-1/2") starts at `i`, return its end.
    private static func resultToken(at i: String.Index, in text: String) -> String.Index? {
        let rest = text[i...]
        for result in ["1-0", "0-1", "1/2-1/2"] {
            if rest.hasPrefix(result) {
                return rest.index(rest.startIndex, offsetBy: result.count)
            }
        }
        return nil
    }
}

/// SAN normalisation for matching engine output against PGN tokens:
/// strips check/mate annotations and converts `e8(Q)` to `e8=Q`.
public enum SAN {
    public static func normalize(_ san: String) -> String {
        var s = san.trimmingCharacters(in: .whitespaces)
        while let last = s.last, "+#?!".contains(last) {
            s.removeLast()
        }
        // e8(Q) -> e8=Q
        if let open = s.firstIndex(of: "("), s.hasSuffix(")") {
            let base = String(s[s.startIndex..<open])
            let pieceEnd = s.index(before: s.endIndex)
            let piece = s[s.index(after: open)..<pieceEnd]
            s = base + "=" + piece
        }
        return s
    }
}