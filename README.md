# Chess Analyzer — iOS chess analysis app

**Chess Analyzer** is an iOS app that downloads games from **chess.com** and
**Lichess** accounts and analyzes them locally with the Hobbes chess engine:
chess.com-style move classification (Brilliant → Blunder), per-side accuracy,
and an interactive "find the better move" training mode that pauses on
mistakes and blunders.

Everything runs on-device: games are fetched from the platforms' public
(no-auth) APIs, and analysis uses the Hobbes engine static library linked into
the app. Nothing leaves the device except the game-fetch requests.

## Setup

The engine lives in the Hobbes repository (default
`~/Developer/Rust/hobbes-chess-engine`; override with `ENGINE_REPO`). From
this directory:

```sh
rustup target add aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios  # one-time
brew install xcodegen                                                        # one-time
./setup.sh
```

`setup.sh` builds the engine XCFramework (device arm64 + a fat arm64/x86_64
simulator slice) from the engine repo, regenerates the UniFFI Swift bindings,
stages them under `Frameworks/`, and runs `xcodegen` to produce
`ChessAnalyzer.xcodeproj`. Open the project in Xcode and run it on any
iOS 16+ simulator or device.

Re-run `./setup.sh` after changing the engine, the FFI surface, or
`project.yml`.

## Using the app

1. **Add accounts** — enter a chess.com or Lichess username (no password).
   The last 100 games are fetched automatically.
2. **Download all games** — per-account button; walks the full archive with
   progress and cancel. The game history has a search bar for finding
   games by player (opponent) name.
3. **Sync** — pull-to-refresh, the per-account "Sync now" button, or
   automatic throttled sync when the app returns to the foreground.
4. **Analyze** — open a game; analysis starts automatically (or tap
   "Analyze"). The summary bar shows both sides' accuracy; tap it for the
   full breakdown (classification counts, worst moments).
5. **Training mode** — during playback the game pauses on mistakes and
   blunders (inaccuracies too, if enabled) and asks you to find the
   improvement on the board. By default only your own moves pause the game;
   enable "Include opponent's moves" to also find the best moves for your
   opponent's mistakes. Find the engine's best move for a congratulation;
   otherwise the best move is shown on the board with an arrow and explained
   in plain chess language ("wins material", "develops a piece toward the
   center", "delivers checkmate", …). The previous move's from/to squares are
   highlighted during playback and pauses.

Analysis speed per position is configurable (Quick 1 s / Normal 3 s / Deep 5 s);
an 80-move game therefore takes a few minutes at Normal. Results are cached
per game and shown instantly on reopen, but they expire after one week or
whenever the speed setting changes — the app re-runs them automatically.

## Architecture

```
ChessAnalyzer/             SwiftUI app target
  AppModel.swift           profiles, sync orchestration, analysis state
  Models.swift             platform models (profiles, games) + FEN reader
  Store.swift              JSON persistence (profiles, games, analyses)
  Services/                LichessService, ChessComService (public APIs)
  Views/                   profile list, game list, review, board, accuracy
  Views/ChessPieceShape.swift  vector chess pieces (no font glyphs)
  Assets.xcassets          app icon (pawn-takes-queen artwork)
project.yml                xcodegen spec
setup.sh                   engine artifacts + project generation
```

All chess-domain logic lives in the Rust engine and crosses the UniFFI
boundary — the Swift app is platform glue only (HTTP services, storage, UI):

- `parsePgn(text:)` — PGN parsing (comments/variations/NAGs/promotions)
- `replayGame(startFen:movesSan:)` — SAN → UCI replay with position FENs
- `analyzeGame(startFen:movesSan:movetimeMs:listener:)` — the full pipeline:
  per-ply losses, chess.com-style classifications, per-side accuracy, and
  rule-based explanations, with progress callbacks

That keeps one implementation of the tricky logic (PGN parsing, loss maths,
classification, explanations), unit-tested in the engine's Rust test suite.
A future Android app reuses the same logic via generated Kotlin bindings
(`make kotlin-bindings` in the engine repo + cargo-ndk); only the HTTP,
storage, and UI layers would be written per platform.

## Notes and known limitations

- **Rate limits**: chess.com requests are spaced 1.5 s apart and honour
  `Retry-After`; Lichess paging is gentle and retries once on 429.
- **Classification/accuracy** are chess.com-*style* approximations: the
  exact bands and accuracy formula chess.com uses are not public. Bands and
  the accuracy curve live in the engine's `src/analysis/classification.rs`
  and are documented there. "Brilliant" is approximated (a quiet engine-best
  move that sacrifices material while the position stays sound).
- **No opening-book detection**, so there is no "Book" classification —
  offline book data would be needed.
- **Standard rules only**: Chess960/variant games from chess.com archives
  will fail replay and show a friendly error instead of misanalyzing.
- **Mates** are normalised to a ±9000-scale so loss maths stays uniform;
  the FFI layer guarantees mate scores never leak raw engine sentinels.
- The x86_64 simulator slice is built with baseline `+avx2` (the engine's
  evaluation requires SIMD; every Intel Mac that runs current iOS
  simulators has AVX2, and Apple Silicon uses the arm64 slice).