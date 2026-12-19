import SwiftUI

/// Vector chess pieces drawn from code — no font glyphs.
///
/// All geometry lives in a 100x100 design space (y grows downward); the
/// caller scales it to the square size. Each piece is a single union-shaped
/// `Path` (filled + stroked), plus small detail strokes for the knight's eye
/// and the bishop's mitre slit. The same geometry backs the app icon.
struct ChessPieceShape: View {
    /// FEN-style piece character; uppercase = white.
    let piece: Character

    private var isWhite: Bool { piece.isUppercase }

    private var fill: Color {
        isWhite ? Color(red: 0.976, green: 0.965, blue: 0.937)
                : Color(red: 0.157, green: 0.149, blue: 0.188)
    }

    private var outline: Color {
        isWhite ? Color(red: 0.227, green: 0.212, blue: 0.188)
                : Color(red: 0.047, green: 0.043, blue: 0.063)
    }

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            ZStack(alignment: .topLeading) {
                piecePath
                    .fill(fill, style: FillStyle())
                    .overlay {
                        piecePath.stroke(
                            outline,
                            style: StrokeStyle(lineWidth: 2.4, lineJoin: .round, miterLimit: 3)
                        )
                    }
                detailPaths
            }
            .frame(width: 100, height: 100)
            .scaleEffect(side / 100, anchor: .topLeading)
            .shadow(color: .black.opacity(0.28), radius: side * 0.012, x: 0, y: side * 0.018)
        }
    }

    // MARK: Paths

    private var piecePath: Path {
        var path = Path()
        PieceGeometry.add(to: &path, piece: Character(piece.lowercased()))
        return path
    }

    /// Eye / slit / decoration strokes, drawn on top of the fill.
    /// Paths use the same 100x100 space as the piece itself.
    @ViewBuilder
    private var detailPaths: some View {
        switch piece.lowercased() {
        case "n":
            PieceGeometry.path(for: "n", detail: .eye)
                .fill(outline)
        case "b":
            PieceGeometry.path(for: "b", detail: .slit)
                .stroke(outline, style: StrokeStyle(lineWidth: 2.8, lineCap: .round))
        case "q":
            PieceGeometry.path(for: "q", detail: .folds)
                .stroke(outline.opacity(0.45), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
        default:
            EmptyView()
        }
    }
}

/// The shared piece geometry: every shape in the 100x100 design space.
enum PieceGeometry {
    enum Detail { case eye, slit, folds }

    // MARK: Main shapes

    static func add(to path: inout Path, piece: Character) {
        switch piece {
        case "p":
            addBase(to: &path)
            addFlare(to: &path, topY: 50, topHalf: 13, concave: 6)
            addEllipse(to: &path, 50, 49, 15, 4.5)
            addCircle(to: &path, 50, 28, 13.5)
        case "r":
            addBase(to: &path)
            polygon(to: &path, [(36, 40), (64, 40), (70, 80), (30, 80)])
            polygon(to: &path, [(33, 30), (67, 30), (64, 40), (36, 40)])
            polygon(to: &path, [
                (28, 30), (28, 12), (34, 12), (34, 19), (40, 19), (40, 12), (47, 12), (47, 19),
                (53, 19), (53, 12), (60, 12), (60, 19), (66, 19), (66, 12), (72, 12), (72, 30),
            ])
        case "b":
            addBase(to: &path)
            addFlare(to: &path, topY: 56, topHalf: 14, concave: 6)
            addEllipse(to: &path, 50, 52, 17, 5)
            var mitre = Path()
            addQuad(to: &mitre, from: (50, 17), control: (30, 30), to: (33, 46))
            addQuad(to: &mitre, from: (33, 46), control: (50, 56), to: (67, 46))
            addQuad(to: &mitre, from: (67, 46), control: (70, 30), to: (50, 17))
            mitre.closeSubpath()
            path.addPath(mitre)
            addCircle(to: &path, 50, 12, 5.5)
        case "q":
            addBase(to: &path)
            polygon(to: &path, [
                (24, 15), (31, 33), (36, 11), (43, 31), (50, 8), (57, 31), (64, 11), (69, 33),
                (76, 15), (71, 36), (29, 36),
            ])
            addEllipse(to: &path, 50, 37, 24, 5.5)
            polygon(to: &path, [(30, 39), (70, 39), (63, 58), (37, 58)])
            addEllipse(to: &path, 50, 59, 17, 4.5)
            addFlare(to: &path, topY: 61, topHalf: 13, concave: 5)
            for (x, y) in [(24.0, 13.0), (36, 9), (50, 6), (64, 9), (76, 13)] {
                addCircle(to: &path, x, y, 4.5)
            }
        case "k":
            addBase(to: &path)
            var crown = Path()
            addQuad(to: &crown, from: (27, 38), control: (38, 22), to: (50, 24))
            addQuad(to: &crown, from: (50, 24), control: (62, 22), to: (73, 38))
            crown.addLine(to: CGPoint(x: 27, y: 38))
            crown.closeSubpath()
            path.addPath(crown)
            addEllipse(to: &path, 50, 39, 24, 5.5)
            polygon(to: &path, [(30, 41), (70, 41), (63, 59), (37, 59)])
            addEllipse(to: &path, 50, 60, 16, 4.5)
            addFlare(to: &path, topY: 62, topHalf: 12, concave: 5)
            polygon(to: &path, [(46.5, 3), (53.5, 3), (53.5, 24), (46.5, 24)])
            polygon(to: &path, [(38, 9.5), (62, 9.5), (62, 16.5), (38, 16.5)])
        case "n":
            addBase(to: &path)
            var head = Path()
            head.move(to: CGPoint(x: 30, y: 80))
            addCubic(to: &head, from: (30, 80), c1: (25, 64), c2: (22, 54), to: (24, 44))
            addQuad(to: &head, from: (24, 44), control: (16, 41), to: (20, 33))
            addQuad(to: &head, from: (20, 33), control: (23, 23), to: (33, 17))
            for p in [(38.0, 8.0), (45, 15), (53, 6), (59, 14)] {
                head.addLine(to: CGPoint(x: p.0, y: p.1))
            }
            addCubic(to: &head, from: (59, 14), c1: (71, 22), c2: (75, 34), to: (72, 48))
            addCubic(to: &head, from: (72, 48), c1: (69, 62), c2: (66, 70), to: (70, 80))
            head.addLine(to: CGPoint(x: 30, y: 80))
            head.closeSubpath()
            path.addPath(head)
        default:
            break
        }
    }

    // MARK: Detail strokes

    static func path(for piece: Character, detail: Detail) -> Path {
        var path = Path()
        switch (piece, detail) {
        case ("n", .eye):
            addCircle(to: &path, 35, 31, 1.8)
        case ("b", .slit):
            path.move(to: CGPoint(x: 59, y: 25))
            path.addLine(to: CGPoint(x: 47, y: 41))
        case ("q", .folds):
            path.move(to: CGPoint(x: 35, y: 44))
            path.addLine(to: CGPoint(x: 38, y: 54))
            path.move(to: CGPoint(x: 65, y: 44))
            path.addLine(to: CGPoint(x: 62, y: 54))
        default:
            break
        }
        return path
    }

    // MARK: Primitive builders

    /// The shared pedestal: lip ellipse + flared foot.
    private static func addBase(to path: inout Path) {
        polygon(to: &path, [(26, 80), (74, 80), (78, 90), (22, 90)])
        addEllipse(to: &path, 50, 80.5, 25, 4)
    }

    /// Concave flare from a collar down to the pedestal.
    private static func addFlare(to path: inout Path, topY: Double, topHalf: Double,
                                 botY: Double = 80, botHalf: Double = 20, concave: Double) {
        var flare = Path()
        addCubic(to: &flare, from: (50 - topHalf, topY),
                 c1: (50 - topHalf + 2, topY + 10),
                 c2: (50 - botHalf - concave, botY - 12),
                 to: (50 - botHalf, botY))
        addCubic(to: &flare, from: (50 + topHalf, topY),
                 c1: (50 + topHalf - 2, topY + 10),
                 c2: (50 + botHalf + concave, botY - 12),
                 to: (50 + botHalf, botY))
        flare.addLine(to: CGPoint(x: 50 - botHalf, y: botY))
        flare.closeSubpath()
        path.addPath(flare)
    }

    private static func polygon(to path: inout Path, _ points: [(Double, Double)]) {
        guard let first = points.first else { return }
        path.move(to: CGPoint(x: first.0, y: first.1))
        for p in points.dropFirst() {
            path.addLine(to: CGPoint(x: p.0, y: p.1))
        }
        path.closeSubpath()
    }

    private static func addCircle(to path: inout Path, _ x: Double, _ y: Double, _ r: Double) {
        addEllipse(to: &path, x, y, r, r)
    }

    private static func addEllipse(to path: inout Path, _ x: Double, _ y: Double,
                                   _ rx: Double, _ ry: Double) {
        path.addEllipse(in: CGRect(x: x - rx, y: y - ry, width: rx * 2, height: ry * 2))
    }

    private static func addQuad(to path: inout Path, from: (Double, Double),
                                control: (Double, Double), to: (Double, Double)) {
        if path.currentPoint == nil ||
           path.currentPoint != CGPoint(x: from.0, y: from.1) {
            path.move(to: CGPoint(x: from.0, y: from.1))
        }
        path.addQuadCurve(to: CGPoint(x: to.0, y: to.1), control: CGPoint(x: control.0, y: control.1))
    }

    private static func addCubic(to path: inout Path, from: (Double, Double),
                                 c1: (Double, Double), c2: (Double, Double), to: (Double, Double)) {
        if path.currentPoint == nil ||
           path.currentPoint != CGPoint(x: from.0, y: from.1) {
            path.move(to: CGPoint(x: from.0, y: from.1))
        }
        path.addCurve(to: CGPoint(x: to.0, y: to.1),
                      control1: CGPoint(x: c1.0, y: c1.1),
                      control2: CGPoint(x: c2.0, y: c2.1))
    }
}