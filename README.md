# Chess Analyzer — iOS chess analysis app

[![CI](https://github.com/athieman/chess-analyzer-app/actions/workflows/ci.yml/badge.svg)](https://github.com/athieman/chess-analyzer-app/actions/workflows/ci.yml)

**Chess Analyzer** is an iOS app that downloads games from **chess.com** and
**Lichess** accounts and analyzes them locally with the Stockfish 19 chess engine:
chess.com-style move classification (Book → Brilliant → … → Blunder), an
evaluation bar with win percentage, and an interactive "find the better move"
training mode that pauses on mistakes and blunders.

Everything runs on-device: games are fetched from the platforms' public
(no-auth) APIs, and analysis uses the Stockfish engine bundled with the app —
a static Rust analysis library plus a Stockfish dylib pair selected at runtime
(dotprod on A13+ Apple silicon, baseline NEON elsewhere). Nothing leaves the
device except the game-fetch requests.

## Setup

The engine lives in the chess-analyzer-engine repository (default
`~/Developer/Rust/chess-analyzer-engine`; override with `ENGINE_REPO`). From
this directory:

```sh
rustup target add aarch64-apple-ios aarch64-apple-ios-sim  # one-time
brew install xcodegen                                                        # one-time
./setup.sh
```

`setup.sh` builds the engine XCFramework (device arm64 + arm64 simulator;
each slice carries the dotprod/baseline Stockfish dylib pair) from the engine
repo, regenerates the UniFFI Swift bindings, stages them under
`Frameworks/`, and runs `xcodegen` to produce
`ChessAnalyzer.xcodeproj`. Open the project in Xcode and run it on any
iOS 16+ simulator or device.

Re-running `setup.sh` is always safe: everything the project needs — app,
unit-test target, and scheme — is declared in `project.yml`.

## Using the app

1. **Add accounts** — enter a chess.com or Lichess username (no password).
   The full game history downloads automatically, batch by batch, with
   progress and a cancel button.
2. **Browse** — the account page groups games by month (newest first,
   collapsed), shows W/D/L/? pills that filter on tap, and has a search bar
   for finding games by opponent name.
3. **Sync** — pull-to-refresh, the "Check for new games" button, or
   automatic throttled sync when the app returns to the foreground. Sync
   only pulls games finished since the last sync.
4. **Analyze** — open a game; analysis starts the moment it opens and
   classifies moves as they play back, with icons on the moved piece, an
   evaluation bar (win percentage in the middle, score at the winning end),
   captured pieces and material advantage next to the player names, and the
   game-ending reason when it finishes.
5. **Training mode** — during playback the game pauses on mistakes and
   blunders (inaccuracies too, if enabled) and asks you to find the
   improvement on the board ("Try to find a better move."). Find the
   engine's best move for a congratulation; otherwise the best move is shown
   with a blue arrow and explained in plain chess language with real
   tactical reasons. A spoken voice (selected from common American first
   names) reads the explanations; Personal Voices are excluded on purpose,
   and the voice says "captures", never "x", and file letters as letter
   names ("ay 4").
6. **Explore** — during review you can play moves that were never played
   (they branch into a row below the game tree, analyzed like real moves),
   flip the board, and tap a piece to see its legal moves.

Analysis speed per position is configurable (Quick 100 ms / Normal 1 s /
Deep 10 s). The home-screen setting is the default (the Analyze All page
pre-selects Quick until you choose a speed); each game can pin
its own speed from the review toolbar (a gear-menu choice that survives
re-downloads), so "Analyze All" can respect per-game choices and you
can Deep-analyze only the games worth it. Results are cached per game
and shown instantly on reopen; an analysis never expires with age — it
is only re-run when that game's speed or the engine build changes.
Games themselves never expire.

**Backup** — Home → Export Backup writes the whole library (accounts,
games, analyses) to one JSON file for Files/AirDrop; Import Backup merges
it back. Download All fetches three archives at a time but keeps the
polite pacing of a 100 ms pause per 10 games.

## Testing

Two test targets:

- **ChessAnalyzerTests** (131 tests) — pure logic: capture walking (en
  passant both sides, promotion captures, castling, sorting), SAN → speech
  conversions, opening classification and repertoire grouping from the
  player's perspective, evaluation-bar maths, end-of-game wording, export
  formatting, PGN file import (splitter, header mapping, stable ids),
  time-control categorisation, and analysis-speed resolution — plus the platform services
  against a mocked transport (profile parsing, NDJSON/archive game streams,
  429/5xx retry policies, fetch strategies), the store (round-trips,
  corruption tolerance, backup export/import), and AppModel orchestration
  (add/remove profiles, download-all paging and archive walking,
  incremental sync, error surfacing, and the analyze-everything queue).
- **ChessAnalyzerUITests** (10 journeys) — the real app, launched on the
  simulator and tapped like a user would: home screen, account page and
  its bottom tabs, Analyze All (start → progress → cancel), a game review
  whose analysis starts on its own, a full move against Stockfish, a
  Repertoire drill-down, a solved puzzle, a drag-and-drop move, a training
  pause with the game-end dialog and post-game exploration, and a
  promotion pick. Self-seeding (`SEED_TEST_DATA`) and network-free
  (`SKIP_NETWORK_SYNC`); run against the TEST simulator only.

Run with Cmd+U in Xcode, or:

```sh
xcodebuild test -project ChessAnalyzer.xcodeproj -scheme ChessAnalyzer \
  -destination 'platform=iOS Simulator,id=391D4CDB-D218-4195-9BB1-9F69254CB6A3' \
  -derivedDataPath /tmp/ca-test
```

`ci/run-tests.sh` runs the same suite headlessly on whatever iPhone
simulator is available (or a given UDID). It exists so the suite can run
unattended: the UI journeys guard against UI-copy drift — exact-label
queries have gone stale against renamed buttons before, and only a regular
run notices. `ci/com.chessanalyzer.nightly-tests.plist` is a LaunchAgent
template that schedules it nightly at 03:00 (install instructions in the
file's comment; results land in `~/Library/Logs/ChessAnalyzerTests.log`).

The engine's own Rust suite (`cargo test` in the engine repo, ~110 tests)
runs in GitHub CI on every push (`.github/workflows/ci.yml`); this repo's
workflow builds the engine and runs both test targets on every push.

## Deploying

- **Sims**: build, then `xcrun simctl install <udid> <app path>`.
  - `391D4CDB-…` — test simulator, safe to wipe.
  - `46EC2843-…` — **the data simulator holding the real game library.
    NEVER wipe it; update-only installs.**
- **Phone** (free development team, so the provisioning profile expires
  weekly and needs a redeploy):

  ```sh
  xcodebuild -project ChessAnalyzer.xcodeproj -scheme ChessAnalyzer \
    -destination 'id=00008140-000E64363C8B001C' -derivedDataPath /tmp/ca-device build
  xcrun devicectl device install app --device 00008140-000E64363C8B001C \
    /tmp/ca-device/Build/Products/Debug-iphoneos/ChessAnalyzer.app
  ```

## Storage and startup

Games and analyses live in one SQLite database (`chessanalyzer.sqlite`, WAL
mode) — the source of truth for the library. It replaced a
one-file-per-record layout, which was the wrong shape for reading: a
172k-game library took ~29s to decode file-by-file at launch, then was
mitigated with decoded bundle caches that the database supersedes outright.
A load is a single query per account plus a chunked JSON decode; saves are
one transaction of row upserts.

- **Lazy migration**: accounts still in the old per-file layout are moved
into the database on their first read (`Store.migrateLegacyAccountIfNeeded`)
— games first (their pass builds the slug→game-id map analyses need), then
analyses. Rows commit before the legacy directories are removed, and
`INSERT OR IGNORE` makes a repeated migration harmless.
- **Lazy loading**: startup reads only the profile index, so the home
screen appears immediately. An account's games are decoded the first time
its page opens (`AppModel.ensureGamesLoaded`); the resume route is the one
exception and loads just its own account. Nothing holds every account's
library in memory at once, and a memory-pressure warning evicts every
account's games except the visible one (`evictGamesUnderPressure`).
- The startup log (`[startup]` os_log category) records per-account load
counts and timings.

## Updating the engine

After changing the engine repo, either re-run `./setup.sh` (full rebuild +
project regeneration) or, from the engine repo, `make ios-app` (rebuild +
sync the framework and bindings here without touching the Xcode project).
Then rebuild the app. Stored analyses from the previous engine build are
invalidated automatically — the engine embeds a build fingerprint — so no
manual cache clearing is needed.

## Architecture

```
ChessAnalyzer/             SwiftUI app target
  AppModel.swift           profiles, sync orchestration, analysis state
  Models.swift             platform models (profiles, games) + FEN reader
  Store.swift              JSON persistence, bundled decode caches, backup
  Logic/                   pure testable logic (capture walking)
  Services/                chess.com + Lichess HTTP, speech synthesis
  Views/                   SwiftUI screens
ChessAnalyzerTests/        XCTest target (capture logic, speech text)
project.yml                xcodegen spec (app, tests, scheme)
setup.sh                   engine artifacts + project generation
Frameworks/                engine xcframework + bindings (generated, gitignored)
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

## What's new

- **PGN import** — analyze games from any PGN file (a friend's games, a
  bulk export, a famous game); content-hashed ids make re-imports replace
  rather than duplicate. Imported games live under their own "Imported
  games" library.
- **Scout an opponent** — download an opponent's recent games (no account
  added) and see their record, color splits, average rating, and repertoire
  before the game. Optionally run the engine over their last 25 games for
  accuracy, blunder rate, and weak-phase summaries — on demand, nothing
  stored.
- **Game filters** — search by opponent plus speed (bullet/blitz/rapid/
  classical), date range, and result pills; counts update with the filters.
- **Marathon review** — the review toolbar's next-game button chains
  reviews through the account's games, newest to oldest.
- **Sound effects and board themes** — synthesized move/capture sounds
  (toggleable) and three board color schemes.
- **Chess960** — 960 games from the platforms replay and analyze correctly.

- **Play vs Stockfish** — play a full game against the engine (Casual,
  Club, or Strong), with optional clocks and undo. Endings are judged by
  the engine itself (checkmate, stalemate, flag).
- **Puzzles from your games** — every mistake and blunder in your analyzed
  games becomes a practice puzzle; solve history resurfaces puzzles after
  a week. Account page → Puzzles tab.
- **Stats** — rating over time, overall and per-color records, and your
  most common openings. Account page → Stats tab.
- **Repertoire** — your openings grouped by the first two moves with W/D/L
  per family; tap one to see its games. Account page → Repertoire tab.
- **Export** — the account page exports all games as PGN or CSV.
- **iPad** — the review screen puts the board beside its controls on
  wide screens.

## Notes and known limitations

- **Rate limits**: Download All fetches three chess.com archives at a time
  with a 100 ms pause per 10 games and honours `Retry-After`; Lichess
  paging is gentle and retries once on 429.
- **Classification/accuracy** are chess.com-*style* approximations: the
  exact bands and accuracy formula chess.com uses are not public. Bands and
  the accuracy curve live in the engine's `src/analysis/classification.rs`
  and are documented there. "Brilliant" is approximated (a quiet engine-best
  move that sacrifices material while the position stays sound).
- **Book moves** are detected by the engine's embedded opening book
  (`src/analysis/book.rs`); they are labeled Book and excluded from
  accuracy, like chess.com.
- **Standard rules and Chess960**: 960 games replay and analyze from their
  PGN's FEN header (Stockfish supports 960 natively). Non-standard variants
  (crazyhouse, etc.) still fail replay with a friendly error.
- **Lichess end reasons on older games**: games downloaded before the
  end-reason mapping was fixed (December 2026) stored no end reason, and
  incremental sync never revisits them. Deleting the account and adding it
  again backfills: the full download overwrites records by game id.
- **Score scale**: Stockfish 19 formats non-decisive scores through a
  material-dependent transform, which can emit absurd "centipawn" values
  in material-sparse positions (observed +9165cp in a five-pawn endgame).
  The engine's shim clamps non-mate scores to ±3000cp so the
  classification bands and the evaluation bar stay on a meaningful scale.
- **Mates** are normalised to a ±9000-scale so loss maths stays uniform;
  the FFI layer guarantees mate scores never leak raw engine sentinels.
- The engine picks its Stockfish binary at runtime: a dotprod build on
  A13+ Apple silicon (meaningfully faster NNUE inference), baseline NEON
  elsewhere. The simulator slice is arm64-only (Apple Silicon).

## Engine credit

Analysis is powered by [Stockfish](https://github.com/official-stockfish/Stockfish)
(Stockfish developers), used under the GNU General Public License v3. The app
and engine are distributed under the same license (GPLv3 — full text in the
repository's `LICENSE` file and `ChessAnalyzer/EngineLicense-GPL-3.0.txt`,
also shown in the app's About page).
