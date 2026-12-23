import SwiftUI

/// Chess pieces rendered from the bundled SVG artwork in `Pieces/`.
///
/// The SVGs are the single source of truth: each uses a 100x100 viewBox and
/// paints with `currentColor` (the piece body) plus two theme variables,
/// `--chess-seam` (outlines/details) and `--chess-highlight` (collars and
/// shine). This view maps those to the app's white/black palettes, so one
/// set of six shapes serves both sides. Artwork is parsed once and cached.
struct ChessPieceShape: View {
    /// FEN-style piece character; uppercase = white.
    let piece: Character

    private var isWhite: Bool { piece.isUppercase }

    private var bodyColor: Color {
        isWhite ? Color(red: 0.976, green: 0.965, blue: 0.937)
                : Color(red: 0.173, green: 0.161, blue: 0.208)
    }

    private var seam: Color {
        isWhite ? Color(red: 0.227, green: 0.212, blue: 0.188)
                : Color(red: 0.047, green: 0.043, blue: 0.063)
    }

    private var highlight: Color {
        isWhite ? Color(red: 0.839, green: 0.804, blue: 0.729)
                : Color(red: 0.420, green: 0.400, blue: 0.471)
    }

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            ZStack(alignment: .topLeading) {
                ForEach(Array(PieceArt.artwork(for: piece).enumerated()), id: \.offset) { _, element in
                    if let fill = element.fill {
                        element.path.fill(color(for: fill))
                    }
                    if let stroke = element.stroke {
                        element.path.stroke(
                            color(for: stroke),
                            style: StrokeStyle(
                                lineWidth: element.strokeWidth,
                                lineCap: element.lineCap == .round ? .round : .butt,
                                lineJoin: element.lineJoin == .round ? .round : .miter
                            )
                        )
                    }
                }
            }
            .frame(width: 100, height: 100)
            .scaleEffect(side / 100, anchor: .topLeading)
            .shadow(color: .black.opacity(0.28), radius: side * 0.012, x: 0, y: side * 0.018)
        }
    }

    private func color(for paint: PieceArt.Paint) -> Color {
        switch paint {
        case .body: return bodyColor
        case .seam: return seam
        case .highlight: return highlight
        }
    }
}

/// Parsed SVG artwork for one piece.
enum PieceArt {
    /// A paint reference in the artwork: `currentColor`, `--chess-seam`, or
    /// `--chess-highlight`.
    enum Paint { case body, seam, highlight }

    enum Cap { case round, butt }
    enum Join { case round, miter }

    struct Element {
        var path: Path
        var fill: Paint?
        var stroke: Paint?
        var strokeWidth: CGFloat = 0
        var lineCap: Cap = .butt
        var lineJoin: Join = .miter
    }

    // MARK: Loading

    private static let cache: [Character: [Element]] = {
        // Keyed by piece character, NOT the file name's first character:
        // the knight's file is "knight.svg" but its piece is "n" (and a
        // first-letter key would collide with the king anyway).
        let files: [(name: String, piece: Character)] = [
            ("pawn", "p"), ("knight", "n"), ("bishop", "b"),
            ("rook", "r"), ("queen", "q"), ("king", "k"),
        ]
        var result: [Character: [Element]] = [:]
        for file in files {
            guard let url = Bundle.main.url(forResource: file.name, withExtension: "svg"),
                  let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            result[file.piece] = parse(text)
        }
        return result
    }()

    static func artwork(for piece: Character) -> [Element] {
        cache[Character(piece.lowercased())] ?? []
    }

    // MARK: Parsing

    /// Minimal SVG parser covering the subset used by the piece artwork:
    /// self-closing `<circle>`, `<rect>`, and `<path>` elements with
    /// fill/stroke references to `currentColor`, `var(--chess-seam)`, or
    /// `var(--chess-highlight)`; path data with absolute M/L/H/V/C/Z only.
    static func parse(_ text: String) -> [Element] {
        var elements: [Element] = []
        // Each element tag: <name attrs... />
        var rest = Substring(text)
        while let open = rest.firstIndex(of: "<") {
            rest = rest[rest.index(after: open)...]
            guard let nameEnd = rest.firstIndex(where: { $0 == " " || $0 == ">" || $0 == "/" }),
                  let close = rest.firstIndex(of: ">") else { continue }
            let tagName = String(rest[rest.startIndex..<nameEnd])
            guard tagName == "circle" || tagName == "rect" || tagName == "path" else { continue }
            let attrText = String(rest[rest.index(after: nameEnd)..<close])
            rest = rest[rest.index(after: close)...]

            var element = Element(path: Path())
            element.fill = paint(named: "fill", in: attrText)
            element.stroke = paint(named: "stroke", in: attrText)
            element.strokeWidth = number(named: "stroke-width", in: attrText) ?? 0
            element.lineCap = string(named: "stroke-linecap", in: attrText) == "round" ? .round : .butt
            element.lineJoin = string(named: "stroke-linejoin", in: attrText) == "round" ? .round : .miter

            switch tagName {
            case "circle":
                guard let cx = number(named: "cx", in: attrText),
                      let cy = number(named: "cy", in: attrText),
                      let r = number(named: "r", in: attrText) else { continue }
                element.path.addEllipse(in: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
            case "rect":
                guard let x = number(named: "x", in: attrText),
                      let y = number(named: "y", in: attrText),
                      let w = number(named: "width", in: attrText),
                      let h = number(named: "height", in: attrText) else { continue }
                let rx = number(named: "rx", in: attrText) ?? 0
                let rect = CGRect(x: x, y: y, width: w, height: h)
                if rx > 0 { element.path.addRoundedRect(in: rect, cornerSize: CGSize(width: rx, height: rx)) }
                else { element.path.addRect(rect) }
            default: // path
                guard let d = string(named: "d", in: attrText) else { continue }
                element.path = parsePathData(d)
            }
            elements.append(element)
        }
        return elements
    }

    /// Maps an SVG paint attribute to a theme paint reference.
    private static func paint(named name: String, in attrText: String) -> Paint? {
        guard let value = string(named: name, in: attrText) else { return nil }
        if value == "currentColor" { return .body }
        if value.contains("--chess-seam") { return .seam }
        if value.contains("--chess-highlight") { return .highlight }
        return nil // none / other
    }

    private static func string(named name: String, in attrText: String) -> String? {
        guard let range = attrText.range(of: "\(name)=\"") else { return nil }
        let after = range.upperBound
        guard let end = attrText[after...].firstIndex(of: "\"") else { return nil }
        return String(attrText[after..<end])
    }

    private static func number(named name: String, in attrText: String) -> CGFloat? {
        guard let raw = string(named: name, in: attrText) else { return nil }
        return CGFloat(Double(raw) ?? 0)
    }

    /// Parses absolute-coordinate path data (M/L/H/V/C/Z) into a Path.
    static func parsePathData(_ d: String) -> Path {
        var path = Path()
        var x: CGFloat = 0, y: CGFloat = 0
        var startX: CGFloat = 0, startY: CGFloat = 0
        let chars = Array(d)
        var i = 0

        func nextNumber() -> CGFloat {
            var text = ""
            while i < chars.count, !chars[i].isLetter {
                let c = chars[i]
                if c == "-" && !text.isEmpty && text.last != "-" {
                    break
                }
                if c == " " || c == "," || c == "\n" || c == "\t" {
                    if !text.isEmpty { break }
                    i += 1
                    continue
                }
                text.append(c)
                i += 1
            }
            return CGFloat(Double(text) ?? 0)
        }

        while i < chars.count {
            // Skip separators between commands.
            if chars[i] == " " || chars[i] == "," || chars[i] == "\n" || chars[i] == "\t" {
                i += 1
                continue
            }
            let command = chars[i]
            i += 1
            switch command {
            case "M", "m":
                x = nextNumber(); y = nextNumber()
                startX = x; startY = y
                path.move(to: CGPoint(x: x, y: y))
                // Subsequent coordinate pairs are implicit lineto's.
                while i < chars.count, !chars[i].isLetter, chars[i] != " " {
                    let nx = nextNumber(); let ny = nextNumber()
                    x = nx; y = ny
                    path.addLine(to: CGPoint(x: x, y: y))
                }
            case "L", "l":
                while i < chars.count, !chars[i].isLetter {
                    x = nextNumber(); y = nextNumber()
                    path.addLine(to: CGPoint(x: x, y: y))
                }
            case "H", "h":
                while i < chars.count, !chars[i].isLetter {
                    x = nextNumber()
                    path.addLine(to: CGPoint(x: x, y: y))
                }
            case "V", "v":
                while i < chars.count, !chars[i].isLetter {
                    y = nextNumber()
                    path.addLine(to: CGPoint(x: x, y: y))
                }
            case "C", "c":
                while i < chars.count, !chars[i].isLetter {
                    let x1 = nextNumber(); let y1 = nextNumber()
                    let x2 = nextNumber(); let y2 = nextNumber()
                    x = nextNumber(); y = nextNumber()
                    path.addCurve(to: CGPoint(x: x, y: y),
                                  control1: CGPoint(x: x1, y: y1),
                                  control2: CGPoint(x: x2, y: y2))
                }
            case "Z", "z":
                path.closeSubpath()
                x = startX; y = startY
            default:
                break // ignore unknown commands
            }
        }
        return path
    }
}