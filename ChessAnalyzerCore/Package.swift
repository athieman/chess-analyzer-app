// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ChessAnalyzerCore",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "ChessAnalyzerCore", targets: ["ChessAnalyzerCore"])
    ],
    targets: [
        .target(name: "ChessAnalyzerCore"),
        .testTarget(name: "ChessAnalyzerCoreTests", dependencies: ["ChessAnalyzerCore"])
    ]
)