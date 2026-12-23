# App Store listing draft — Chess Reviewer

Copy-paste source for App Store Connect. Character counts noted where the
field has a limit.

## Subtitle (30 chars max)

```
Stockfish review & puzzles
```
(26 chars)

## Promotional text (170 chars max, updatable without a new build)

```
Turn your chess.com and Lichess games into lessons: Stockfish analysis on
your device, every mistake explained, and puzzles built from your own blunders.
```

## Description (4000 chars max)

```
Chess Reviewer turns your chess.com and Lichess games into focused
training — entirely on your iPhone, with no account and no waiting in
cloud queues.

GAME REVIEW
• Import any account by username — full history or recent months,
  multiple accounts side by side
• Every move classified chess.com-style: Book, Brilliant, Best,
  Excellent, Good, Inaccuracy, Mistake, Blunder
• Accuracy scores, an evaluation bar with win percentage, and the
  moments that decided each game
• Step through a game move by move, with plain-English explanations
  you can also hear spoken aloud
• Analysis runs on your device with Stockfish 19 — fast, private, and
  it keeps working with no connection

TRAIN YOUR MISTAKES
• "Find the better move" review that pauses the game exactly where you
  went wrong and asks you to find what the engine saw
• A puzzle bank built from YOUR games: every mistake and blunder
  becomes a position to solve, with solve history that sticks
• Checkmate-aware: the app explains illegal moves ("the king is in
  check") instead of just refusing them

GO DEEPER
• Scout an opponent: pull their recent games and see what they play
  and where they struggle before your next game
• Opening repertoire families: see your results by opening, at a
  glance
• Play vs Stockfish with adjustable strength
• Export games as PGN or CSV; back up and restore your whole library
  as a single file

PRIVATE BY DESIGN
• No account, no sign-up, no analytics, no ads, no tracking
• Your usernames go only to chess.com's and Lichess's public APIs,
  straight from your device
• Everything — games, analyses, puzzles — lives in the app's own
  storage and leaves only if you export it

Chess Reviewer is free software under the GNU General Public License
v3.0. Complete corresponding source code:
https://github.com/athieman/chess-reviewer and
https://github.com/athieman/chess-reviewer-engine. It is built on
Stockfish 19 (GPL-3.0, official-stockfish/Stockfish).

Chess.com and Lichess are trademarks of their respective owners. Chess
Reviewer is not affiliated with or endorsed by them.
```

## Keywords (100 chars max, commas count toward the limit)

```
analysis,blunder,lichess,chesscom,training,opening,repertoire,tactics,improve,coach,game,engine
```

(95 chars. Deliberately excludes chess/review (app name) and
stockfish/puzzles (subtitle) — Apple indexes those automatically and
repeating them wastes space. If you change the subtitle, revisit this.)

## What's New (first version)

```
First release: import your chess.com and Lichess games, review them with
on-device Stockfish analysis, and train the mistakes with puzzles built
from your own games.
```

## App Privacy answers

- App Privacy: **No data collected** (no data is collected, linked, or
  used to track you — the app has no server and no third-party SDKs)
- Tracking: **No** (none, by any definition)
- Privacy policy URL: **https://athieman.github.io/chess-reviewer/privacy.html**

## Support URL

Point at the repo's issue tracker or a one-page site:
https://github.com/athieman/chess-reviewer/issues

## Age rating

Answer "none" to every question → 4+.

## Export compliance

Already handled in the build: `ITSAppUsesNonExemptEncryption = NO`
(standard HTTPS only), so App Store Connect won't ask.