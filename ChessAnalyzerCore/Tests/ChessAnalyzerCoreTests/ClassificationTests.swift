import XCTest
@testable import ChessAnalyzerCore

final class ClassificationTests: XCTestCase {
    func testClassificationBands() {
        // Engine-best moves.
        XCTAssertEqual(classifyMove(lossCp: 0, isEngineBest: true), .best)
        XCTAssertEqual(
            classifyMove(lossCp: 0, isEngineBest: true, brilliantCandidate: true),
            .brilliant
        )
        // Loss bands (non-best moves).
        XCTAssertEqual(classifyMove(lossCp: 10, isEngineBest: false), .excellent)
        XCTAssertEqual(classifyMove(lossCp: 30, isEngineBest: false), .excellent)
        XCTAssertEqual(classifyMove(lossCp: 31, isEngineBest: false), .good)
        XCTAssertEqual(classifyMove(lossCp: 70, isEngineBest: false), .good)
        XCTAssertEqual(classifyMove(lossCp: 71, isEngineBest: false), .inaccuracy)
        XCTAssertEqual(classifyMove(lossCp: 150, isEngineBest: false), .inaccuracy)
        XCTAssertEqual(classifyMove(lossCp: 151, isEngineBest: false), .mistake)
        XCTAssertEqual(classifyMove(lossCp: 300, isEngineBest: false), .mistake)
        XCTAssertEqual(classifyMove(lossCp: 301, isEngineBest: false), .blunder)
    }

    func testWinLossSwingIsBlunder() {
        // Small-ish raw loss but a collapse from winning to losing.
        XCTAssertEqual(
            classifyMove(lossCp: 250, isEngineBest: false, evalBeforeCp: 250, evalAfterCp: -250),
            .blunder
        )
        // Same loss without the swing stays a mistake.
        XCTAssertEqual(
            classifyMove(lossCp: 250, isEngineBest: false, evalBeforeCp: 100, evalAfterCp: -150),
            .mistake
        )
    }

    func testAccuracyIsMonotoneAndBounded() {
        var previous = 101.0
        for loss in [0, 1, 10, 50, 100, 200, 500, 1000, 5000] {
            let acc = accuracyPercent(forCpLoss: loss)
            XCTAssertLessThanOrEqual(acc, previous)
            XCTAssertGreaterThan(acc, 0)
            XCTAssertLessThanOrEqual(acc, 100)
            previous = acc
        }
        XCTAssertEqual(accuracyPercent(forCpLoss: 0), 100.0, accuracy: 1e-9)
    }

    func testMateNormalization() {
        XCTAssertEqual(MateNormalizer.normalize(scoreCp: 0, mate: 3), 9003)
        XCTAssertEqual(MateNormalizer.normalize(scoreCp: 0, mate: -2), -9002)
        XCTAssertEqual(MateNormalizer.normalize(scoreCp: 42, mate: 0), 42)
    }

    func testMaterialDelta() {
        // White captures a black pawn on d5: mover (white) gains 100.
        let capBefore = "rnbqkbnr/ppp1pppp/8/3p4/4P3/8/PPPP1PPP/RNBQKBNR w KQkq d6 0 2"
        let capAfter = "rnbqkbnr/ppp1pppp/8/3P4/8/8/PPPP1PPP/RNBQKBNR b KQkq - 0 2"
        XCTAssertEqual(Material.deltaForMover(before: capBefore, after: capAfter), 100)

        // Promotion: pawn becomes a queen, +800.
        let promoBefore = "4k3/P7/8/8/8/8/8/4K3 w - - 0 1"
        let promoAfter = "Q3k3/8/8/8/8/8/8/4K3 b - - 0 1"
        XCTAssertEqual(Material.deltaForMover(before: promoBefore, after: promoAfter), 800)

        // Black captures a white knight with the f6 knight (mover is black, gains 320).
        let bCapBefore = "rnbqkb1r/pppp1ppp/5n2/4p3/4N3/8/PPPPPPPP/RNBQKB1R b KQkq - 0 3"
        let bCapAfter = "rnbqkb1r/pppp1ppp/8/4p3/4n3/8/PPPPPPPP/RNBQKB1R w KQkq - 0 3"
        XCTAssertEqual(Material.deltaForMover(before: bCapBefore, after: bCapAfter), 320)
    }
}