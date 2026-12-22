import SwiftUI

/// A tap-driven chess board rendered with Unicode pieces.
///
/// - `selectedSquare` / `legalTargets`: selection state driven by the parent
///   (the parent filters the engine's legal moves by the tapped square).
/// - `arrow`: an optional best-move arrow overlay (from-square → to-square).
/// - `highlightSquares`: extra highlighted squares (e.g. last move, the
///   square a blunder was played from).
struct BoardView: View {
    let fen: String
    /// When true the board is shown from Black's side (rank 1 at the top).
    var flipped = false
    /// Square carrying the winner's king, marked with a small gold crown.
    var crownSquare: String? = nil
    var lastMove: (from: String, to: String)? = nil
    var selectedSquare: String? = nil
    var legalTargets: [String] = []
    var highlightSquares: [String] = []
    var arrow: (from: String, to: String)? = nil
    var interactive = false
    /// chess.com-style classification badge drawn on the top-right corner of
    /// the square the last move landed on. Book moves carry an SF Symbol
    /// `icon` in place of a text `glyph`. `label` names the classification
    /// for accessibility: the square element speaks "<label> move" (a bare
    /// icon is not an accessibility element, so the badge needs the label
    /// to be visible to VoiceOver and UI tests at all). `id` is the
    /// classification key, used as the badge's accessibility identifier.
    var moveMark: (glyph: String, icon: String?, tint: Color, id: String, label: String)? = nil
    var onSquareTap: ((String) -> Void)? = nil
    /// Drag-and-drop: fired when a piece is released on a different square.
    /// The parent decides whether the move is legal; an illegal drop simply
    /// resets the piece (no callback beyond this one).
    var onSquareDrag: ((String, String) -> Void)? = nil
    /// A move animating in place of a fen switch: the piece slides from
    /// `from` to `to` while the origin square renders empty. Used when a
    /// puzzle reveals the opponent's preceding move before handing the
    /// board over.
    var slidingPiece: (character: Character, from: String, to: String)? = nil

    /// Board color scheme; the Settings-style picker on the home screen
    /// writes the same key.
    @AppStorage("boardPalette") private var paletteName = BoardPalette.classic.rawValue

    private let files = Array("abcdefgh")
    private let ranks = Array((1...8).map(String.init))

    /// Square the current drag started on, and the finger's position in
    /// board coordinates (nil when no drag is in flight).
    @State private var dragFrom: String?
    @State private var dragPoint: CGPoint?

    /// Rows top→bottom and columns left→right for the current orientation.
    private var displayRanks: [String] { flipped ? ranks : Array(ranks.reversed()) }
    private var displayFiles: [Character] { flipped ? Array(files.reversed()) : files }

    private var placement: [String: Character] {
        Fen.placement(fen) ?? [:]
    }

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            let squareSize = side / 8

            ZStack(alignment: .topLeading) {
                // Squares
                VStack(spacing: 0) {
                    ForEach(displayRanks, id: \.self) { rank in
                        HStack(spacing: 0) {
                            ForEach(displayFiles, id: \.self) { file in
                                let square = "\(file)\(rank)"
                                squareView(square, size: squareSize)
                            }
                        }
                    }
                }

                // Best-move arrow
                if let arrow {
                    arrowView(from: arrow.from, to: arrow.to, size: side)
                        .allowsHitTesting(false)
                }

                // A reveal move slides across the board (puzzle context).
                if let slide = slidingPiece,
                   let start = center(of: slide.from, squareSize: squareSize),
                   let end = center(of: slide.to, squareSize: squareSize) {
                    SlidingPieceView(
                        character: slide.character,
                        start: start, end: end, size: squareSize)
                }

                // The dragged piece floats under the finger; its square
                // renders empty while the drag is in flight.
                if interactive,
                   let from = dragFrom,
                   let point = dragPoint,
                   let piece = placement[from] {
                    ChessPieceShape(piece: piece)
                        .frame(width: squareSize, height: squareSize)
                        .scaleEffect(1.08)
                        .position(point)
                        .shadow(color: .black.opacity(0.35), radius: 4, x: 0, y: 2)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // One zero-threshold drag gesture covers both tap (release
            // without meaningful movement) and drag-and-drop. High priority
            // so the enclosing ScrollView does not steal vertical drags.
            .highPriorityGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard interactive else { return }
                        if dragFrom == nil {
                            guard let start = square(at: value.startLocation, size: side) else { return }
                            dragFrom = start
                        }
                        dragPoint = value.location
                    }
                    .onEnded { value in
                        guard interactive, let from = dragFrom else {
                            dragFrom = nil
                            dragPoint = nil
                            return
                        }
                        defer { dragFrom = nil; dragPoint = nil }
                        let moved = hypot(value.translation.width, value.translation.height)
                        if moved < squareSize * 0.25 {
                            // A tap, however the finger wobbled.
                            onSquareTap?(from)
                        } else if let to = square(at: value.location, size: side), to != from {
                            onSquareDrag?(from, to)
                        }
                        // A drop off the board, or back on the origin square,
                        // resets the piece: no callback.
                    }
            )
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    // MARK: Squares

    @ViewBuilder
    private func squareView(_ square: String, size: CGFloat) -> some View {
        let isLight = BoardRendering.isLightSquare(square)
        let palette = BoardPalette(rawValue: paletteName) ?? .classic
        let base: Color = isLight ? palette.light : palette.dark
        // Board-edge coordinates: opposite the square color for contrast.
        let coordColor: Color = isLight ? palette.lightCoord : palette.darkCoord
        // Leftmost column / bottom row follow the current orientation.
        let isLeftColumn = displayFiles.first == square.first
        let isBottomRow = displayRanks.last == String(square.last ?? " ")

        // The origin square of a sliding reveal move renders empty; the
        // floating piece stands in for it.
        let piece = slidingPiece?.from == square ? nil : placement[square]
        let isDragSource = interactive && square == dragFrom
        let isSelected = square == selectedSquare || isDragSource
        // Targets may carry a promotion suffix ("e8q"); match the square part.
        let isTarget = legalTargets.contains { $0 == square || $0.hasPrefix(square) }
        let isHighlighted = highlightSquares.contains(square)
            || lastMove.map { square == $0.from || square == $0.to } == true

        ZStack {
            Rectangle()
                .fill(base)
                .overlay {
                    if isHighlighted {
                        // Previous move: clear tint plus a ring so the from
                        // and to squares stand out on both square colors.
                        Rectangle().fill(Color.yellow.opacity(0.42))
                        Rectangle()
                            .stroke(Color(red: 0.95, green: 0.78, blue: 0.10),
                                    lineWidth: max(2, size * 0.055))
                    }
                    if isSelected {
                        Rectangle().fill(Color.green.opacity(0.45))
                    }
                }

            if let piece, !isDragSource {
                ChessPieceShape(piece: piece)
                    .padding(size * 0.10)
            }

            // Legal-move markers: a small semi-transparent gray circle on
            // empty squares, a ring on captures.
            if isTarget, interactive {
                if piece == nil {
                    Circle()
                        .fill(Color.gray.opacity(0.45))
                        .frame(width: size * 0.28)
                } else {
                    Circle()
                        .stroke(Color.gray.opacity(0.55), lineWidth: size * 0.08)
                        .padding(size * 0.06)
                }
            }

            // Board-edge coordinates (lichess style): rank numbers on the
            // left column's top-left, file letters on the bottom row's
            // bottom-right.
            if isLeftColumn {
                Text(square.last.map(String.init) ?? "")
                    .font(.system(size: size * 0.17, weight: .semibold))
                    .foregroundStyle(coordColor)
                    .frame(maxWidth: .infinity, maxHeight: .infinity,
                           alignment: .topLeading)
                    .padding(.leading, size * 0.06)
                    .padding(.top, size * 0.04)
            }
            if isBottomRow {
                Text(square.first.map(String.init) ?? "")
                    .font(.system(size: size * 0.17, weight: .semibold))
                    .foregroundStyle(coordColor)
                    .frame(maxWidth: .infinity, maxHeight: .infinity,
                           alignment: .bottomTrailing)
                    .padding(.trailing, size * 0.06)
                    .padding(.bottom, size * 0.04)
            }

            // Gold crown on the winner's king (top-right). When a
            // classification badge occupies the same corner (the king was
            // the last piece moved), the crown steps left of it.
            if crownSquare == square {
                let badgeOccupiesCorner = moveMark != nil && lastMove?.to == square
                VStack {
                    HStack {
                        Spacer()
                        CrownMark()
                            .frame(width: size * 0.30, height: size * 0.26)
                            .shadow(color: .black.opacity(0.5), radius: 1, x: 0, y: 0.5)
                            .padding(.top, size * 0.06)
                            .padding(.trailing, size * 0.06)
                            .padding(.leading, badgeOccupiesCorner ? size * 0.36 : 0)
                    }
                    Spacer()
                }
            }

            // Classification badge on the moved-to square's top-right corner.
            if let mark = moveMark, lastMove?.to == square {
                VStack {
                    HStack {
                        Spacer()
                        Group {
                            if let icon = mark.icon {
                                Image(systemName: icon)
                                    .font(.system(size: size * 0.17, weight: .bold))
                            } else {
                                Text(mark.glyph)
                                    .font(.system(size: size * 0.20, weight: .heavy))
                            }
                        }
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.45), radius: 0.5, x: 0, y: 0.5)
                        .padding(.horizontal, size * 0.055)
                        .padding(.vertical, size * 0.02)
                        .background(mark.tint, in: Capsule())
                        .padding(size * 0.04)
                        .accessibilityIdentifier("move-badge-\(mark.id)")
                        .accessibilityLabel("\(mark.label) move")
                    }
                    Spacer()
                }
            }
        }
        .frame(width: size, height: size)
        // Stable handle for UI tests (and assistive tech): every square is
        // addressable as "square-e2" … "square-h1".
        .accessibilityIdentifier("square-\(square)")
    }

    // MARK: Arrow

    /// The center of a square in board coordinates for the current
    /// orientation.
    private func center(of square: String, squareSize: CGFloat) -> CGPoint? {
        guard let file = square.first, let rank = square.last,
              let col = displayFiles.firstIndex(of: file),
              let row = displayRanks.firstIndex(of: String(rank)) else { return nil }
        return CGPoint(x: (CGFloat(col) + 0.5) * squareSize,
                       y: (CGFloat(row) + 0.5) * squareSize)
    }

    /// A chess.com-style arrow: a thick blue shaft from the origin square to
    /// the destination square, ending in a large filled triangular head.
    @ViewBuilder
    private func arrowView(from: String, to: String, size: CGFloat) -> some View {
        if let start = center(of: from, size: size),
           let end = center(of: to, size: size) {
            GeometryReader { _ in
                let dx = end.x - start.x
                let dy = end.y - start.y
                let length = max(sqrt(dx * dx + dy * dy), 0.001)
                let ux = dx / length
                let uy = dy / length
                // `size` is the whole board; scale features by one square.
                // Deliberately slim and see-through: suggestions annotate,
                // they should not obscure the position.
                let square = size / 8
                let headLength = square * 0.52
                let headWidth = square * 0.58
                let shaftWidth = square * 0.20
                let shaftStart = CGPoint(x: start.x + ux * square * 0.10, y: start.y + uy * square * 0.10)
                // The shaft stops at the head's base: running it under the
                // triangle showed a line through the semi-transparent head.
                let shaftEnd = CGPoint(x: end.x - ux * headLength, y: end.y - uy * headLength)

                let shaft = Path { path in
                    path.move(to: shaftStart)
                    path.addLine(to: shaftEnd)
                }

                // Filled triangle: tip at the destination center, base
                // perpendicular to the direction at the head's start.
                let baseCenter = CGPoint(x: end.x - ux * headLength, y: end.y - uy * headLength)
                let head = Path { path in
                    path.move(to: end)
                    path.addLine(to: CGPoint(x: baseCenter.x - uy * headWidth / 2, y: baseCenter.y + ux * headWidth / 2))
                    path.addLine(to: CGPoint(x: baseCenter.x + uy * headWidth / 2, y: baseCenter.y - ux * headWidth / 2))
                    path.closeSubpath()
                }

                let blue = Color(red: 0.15, green: 0.55, blue: 0.95)
                ZStack {
                    // Thin white casing so the arrow reads on dark squares.
                    shaft.stroke(Color.white.opacity(0.85),
                                 style: StrokeStyle(lineWidth: shaftWidth + square * 0.06, lineCap: .round))
                    head.stroke(Color.white.opacity(0.85),
                                style: StrokeStyle(lineWidth: square * 0.05, lineJoin: .round))
                    shaft.stroke(blue, style: StrokeStyle(lineWidth: shaftWidth, lineCap: .round))
                    head.fill(blue)
                }
                // Composite as one layer before the transparency: SwiftUI
                // would otherwise blend each stroke separately, and the
                // shaft's overlap under the head (and its white casing)
                // double-blended into a visible line.
                .compositingGroup()
                .opacity(0.6)
            }
        }
    }

    private func center(of square: String, size: CGFloat) -> CGPoint? {
        guard let file = square.first, let rankChar = square.last,
              let fileIndex = displayFiles.firstIndex(of: file),
              let rankIndex = displayRanks.firstIndex(of: String(rankChar)) else { return nil }
        let squareSize = size / 8
        let x = (CGFloat(fileIndex) + 0.5) * squareSize
        let y = (CGFloat(rankIndex) + 0.5) * squareSize
        return CGPoint(x: x, y: y)
    }

    // MARK: Interaction

    /// Board-coordinate point → square name, or nil outside the board.
    private func square(at point: CGPoint, size: CGFloat) -> String? {
        let squareSize = size / 8
        let column = Int(point.x / squareSize)
        let row = Int(point.y / squareSize)
        guard (0..<8).contains(column), (0..<8).contains(row) else { return nil }
        return "\(displayFiles[column])\(displayRanks[row])"
    }
}

/// A small gold crown marking the winner's king, drawn in the corner of its
/// square. Shares the app icon's gold.
struct CrownMark: View {
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            Path { p in
                // Three peaks with notches.
                p.move(to: CGPoint(x: w * 0.08, y: h * 0.78))
                p.addLine(to: CGPoint(x: w * 0.08, y: h * 0.18))
                p.addLine(to: CGPoint(x: w * 0.32, y: h * 0.48))
                p.addLine(to: CGPoint(x: w * 0.50, y: h * 0.08))
                p.addLine(to: CGPoint(x: w * 0.68, y: h * 0.48))
                p.addLine(to: CGPoint(x: w * 0.92, y: h * 0.18))
                p.addLine(to: CGPoint(x: w * 0.92, y: h * 0.78))
                p.closeSubpath()
                // Base bar.
                p.addRect(CGRect(x: w * 0.04, y: h * 0.84, width: w * 0.92, height: h * 0.14))
            }
            .fill(Theme.gold)
            .overlay(
                Path { p in
                    p.move(to: CGPoint(x: w * 0.08, y: h * 0.78))
                    p.addLine(to: CGPoint(x: w * 0.08, y: h * 0.18))
                    p.addLine(to: CGPoint(x: w * 0.32, y: h * 0.48))
                    p.addLine(to: CGPoint(x: w * 0.50, y: h * 0.08))
                    p.addLine(to: CGPoint(x: w * 0.68, y: h * 0.48))
                    p.addLine(to: CGPoint(x: w * 0.92, y: h * 0.18))
                    p.addLine(to: CGPoint(x: w * 0.92, y: h * 0.78))
                    p.closeSubpath()
                }
                .stroke(Color(red: 0.30, green: 0.22, blue: 0.06), lineWidth: max(1, w * 0.05))
            )
        }
    }
}
/// The piece that slides from one square to another while a puzzle reveals
/// the opponent's preceding move. It owns its animation state, so every
/// appearance starts fresh from the origin square.
private struct SlidingPieceView: View {
    let character: Character
    let start: CGPoint
    let end: CGPoint
    let size: CGFloat

    @State private var progress: CGFloat = 0

    var body: some View {
        ChessPieceShape(piece: character)
            .frame(width: size * 0.8, height: size * 0.8)
            .position(
                x: start.x + (end.x - start.x) * progress,
                y: start.y + (end.y - start.y) * progress)
            .shadow(color: .black.opacity(0.35), radius: 4, x: 0, y: 2)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.35)) { progress = 1 }
            }
            .allowsHitTesting(false)
    }
}
