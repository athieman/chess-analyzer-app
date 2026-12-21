#!/bin/zsh
# Builds the Chess Analyzer engine artifacts and assembles the Xcode project.
#
#   ./setup.sh          # full setup: engine libs + Swift bindings + xcodegen
#
# The engine is built from the chess-analyzer-engine repository; override its
# location with the ENGINE_REPO environment variable if it lives elsewhere:
#
#   ENGINE_REPO=~/code/chess-analyzer-engine ./setup.sh
#
# Requires: Xcode, xcodegen (brew install xcodegen), and the Rust iOS targets
# (rustup target add aarch64-apple-ios aarch64-apple-ios-sim).
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
ENGINE_REPO="${ENGINE_REPO:-$HOME/Developer/Rust/chess-analyzer-engine}"

if [ ! -f "$ENGINE_REPO/shim/package_ios.sh" ]; then
    echo "error: engine repo not found at $ENGINE_REPO" >&2
    echo "set ENGINE_REPO to its location and re-run" >&2
    exit 1
fi

echo "==> Building engine XCFramework + bindings from $ENGINE_REPO …"
sh "$ENGINE_REPO/shim/package_ios.sh" >/dev/null

echo "==> Staging artifacts under Frameworks/…"
mkdir -p "$PROJECT_DIR/Frameworks/swift" "$PROJECT_DIR/Frameworks/engineFFI-include"
rm -rf "$PROJECT_DIR/Frameworks/ChessAnalyzerEngine.xcframework"
cp -R "$ENGINE_REPO/target/ios/ChessAnalyzerEngine.xcframework" \
      "$PROJECT_DIR/Frameworks/ChessAnalyzerEngine.xcframework"
cp "$ENGINE_REPO/target/ios/swift/chess_analyzer_engine.swift" \
   "$PROJECT_DIR/Frameworks/swift/"
cp "$ENGINE_REPO/target/ios/swift/chess_analyzer_engineFFI.h" \
   "$PROJECT_DIR/Frameworks/engineFFI-include/"
# clang/swift auto-load a directory's module map only when it is named
# module.modulemap; rename the generated one accordingly.
cp "$ENGINE_REPO/target/ios/swift/chess_analyzer_engineFFI.modulemap" \
   "$PROJECT_DIR/Frameworks/engineFFI-include/module.modulemap"

if command -v xcodegen >/dev/null 2>&1; then
    echo "==> Generating Xcode project…"
    (cd "$PROJECT_DIR" && xcodegen generate)
    echo ""
    echo "Done. Open ChessAnalyzer.xcodeproj and run it."
else
    echo ""
    echo "xcodegen not found — install it (brew install xcodegen), then run:"
    echo "  cd $PROJECT_DIR && xcodegen generate"
fi
