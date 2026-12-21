# Chess Analyzer

An iOS chess analysis app. Accounts from chess.com and Lichess are added by
username; their full game history downloads automatically, games are analyzed
move-by-move by the Hobbes engine, and the review screen classifies every move
chess.com-style (book → brilliant → … → blunder) with explanations, an
evaluation bar, training pauses ("try to find a better move"), spoken
feedback, and post-game exploration of positions that were never played.

## Requirements

- Xcode (project targets iOS 16+, built and tested with recent Xcode)
- A Rust toolchain only if you rebuild the engine (see Updating the engine)

## Layout

```
ChessAnalyzer/
  AppModel.swift        App state: profiles, games, sync, analysis orchestration
  Store.swift           JSON-file persistence (profiles, games, analyses, backups)
  Models.swift          GameRecord, PlayerProfile, Fen helpers, GameAnalysis
  Logic/                Pure, testable logic (capture walking)
  Services/             chess.com + Lichess APIs, speech synthesis
  Views/                SwiftUI screens (home, account, review, about)
ChessAnalyzerTests/     XCTest target (capture logic, SAN speech conversion)
Frameworks/             Hobbes engine xcframework + UniFFI bindings (generated,
                        gitignored — see Updating the engine)
```

## Build, run, test

```sh
# Build for the test simulator
xcodebuild -project ChessAnalyzer.xcodeproj -scheme ChessAnalyzer \
  -destination 'platform=iOS Simulator,id=391D4CDB-D218-4195-9BB1-9F69254CB6A3' \
  -derivedDataPath /tmp/ca-build build

# Run the unit tests
xcodebuild test -project ChessAnalyzer.xcodeproj -scheme ChessAnalyzer \
  -destination 'platform=iOS Simulator,id=391D4CDB-D218-4195-9BB1-9F69254CB6A3' \
  -derivedDataPath /tmp/ca-test
```

Or just open `ChessAnalyzer.xcodeproj` in Xcode and hit Cmd+R / Cmd+U.

## Updating the engine

The app links the Hobbes engine as a static library
(`Frameworks/HobbesChessEngine.xcframework`). After changing the engine
repo (`~/Developer/Rust/hobbes-chess-engine`), one command rebuilds it and
syncs everything into the app:

```sh
cd ~/Developer/Rust/hobbes-chess-engine
make ios-app
```

Then rebuild the app. Stored analyses from the previous engine build are
invalidated automatically (the engine embeds a build fingerprint), so no
manual cache clearing is needed. Games are never touched by engine updates —
only evaluations expire (one week).

## Deploying

- **Sims**: build as above, then `xcrun simctl install <udid>
  /tmp/ca-build/Build/Products/Debug-iphonesimulator/ChessAnalyzer.app`.
  - `391D4CDB-…` — test sim, safe to wipe.
  - `46EC2843-…` — **the data sim with the real game library. NEVER wipe it;
    update-only installs.**
- **Phone** (free team, so the profile expires weekly):

  ```sh
  xcodebuild -project ChessAnalyzer.xcodeproj -scheme ChessAnalyzer \
    -destination 'id=00008140-000E64363C8B001C' -derivedDataPath /tmp/ca-device build
  xcrun devicectl device install app --device 00008140-000E64363C8B001C \
    /tmp/ca-device/Build/Products/Debug-iphoneos/ChessAnalyzer.app
  ```

## Notes

- Analysis speed per position: Quick 1s / Normal 3s / Deep 5s. Download All
  paces itself at 100ms per 10 games to stay polite to the chess.com API.
- Speech uses common American first names; Personal Voices are excluded on
  purpose. The voice says "captures", never "x", and file letters as letter
  names ("ay 4").
- Backup: Home → Export Backup writes the whole library to one JSON file
  (share via Files/AirDrop); Import Backup merges it back.

## Engine credit

Analysis is powered by [Hobbes](https://github.com/kelseyde/hobbes-chess-engine)
by Dan Kelsey, used under the MIT license (full text:
`ChessAnalyzer/HobbesEngine-LICENSE.txt`, also shown in the app's About page).
