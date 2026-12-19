#!/bin/zsh
# Builds the Hobbes engine artifacts and assembles the Chess Analyzer Xcode project.
#
#   ./setup.sh          # full setup: engine libs + Swift bindings + xcodegen
#
# The engine is built from the Hobbes repository; override its location with
# the ENGINE_REPO environment variable if it lives elsewhere:
#
#   ENGINE_REPO=~/code/hobbes-chess-engine ./setup.sh
#
# Requires: Xcode, xcodegen (brew install xcodegen), and the Rust iOS targets
# (rustup target add aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios).
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
ENGINE_REPO="${ENGINE_REPO:-$HOME/Developer/Rust/hobbes-chess-engine}"

if [ ! -f "$ENGINE_REPO/Makefile" ]; then
    echo "error: Hobbes engine repo not found at $ENGINE_REPO" >&2
    echo "set ENGINE_REPO to its location and re-run" >&2
    exit 1
fi

echo "==> Building engine XCFramework from $ENGINE_REPO …"
make -C "$ENGINE_REPO" ios >/dev/null

echo "==> Generating Swift bindings…"
make -C "$ENGINE_REPO" ios-swift >/dev/null

echo "==> Staging artifacts under Frameworks/…"
mkdir -p "$PROJECT_DIR/Frameworks/swift" "$PROJECT_DIR/Frameworks/hobbesFFI-include"
rm -rf "$PROJECT_DIR/Frameworks/HobbesChessEngine.xcframework"
cp -R "$ENGINE_REPO/target/ios/hobbes-chess-engine.xcframework" \
      "$PROJECT_DIR/Frameworks/HobbesChessEngine.xcframework"
cp "$ENGINE_REPO/target/ios/swift/hobbes.swift" "$PROJECT_DIR/Frameworks/swift/"
cp "$ENGINE_REPO/target/ios/swift/hobbesFFI.h" "$PROJECT_DIR/Frameworks/hobbesFFI-include/"
# clang/swift auto-load a directory's module map only when it is named
# module.modulemap; rename the generated one accordingly.
cp "$ENGINE_REPO/target/ios/swift/hobbesFFI.modulemap" \
   "$PROJECT_DIR/Frameworks/hobbesFFI-include/module.modulemap"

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