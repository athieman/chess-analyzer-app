#!/bin/zsh
# Run the full test suite (unit tests + UI journeys) on an iOS simulator.
#
# Usage:
#   ./ci/run-tests.sh            # picks the first available iPhone simulator
#   ./ci/run-tests.sh <UDID>     # targets a specific simulator
#
# Designed to run unattended (see com.chessanalyzer.nightly-tests.plist in
# this folder): the UI journeys relaunch the app with SEED_TEST_DATA=1 and
# SKIP_NETWORK_SYNC=1, so they never touch a real library or the network.
# The suite is the guard against UI-copy drift — exact-label queries in the
# journeys have gone stale against renamed buttons before, and nothing else
# would have noticed.

set -euo pipefail
cd "$(dirname "$0")/.."

PROJECT=ChessReviewer.xcodeproj
SCHEME=ChessReviewer

if [[ -n "${1:-}" ]]; then
    DEST="platform=iOS Simulator,id=$1"
else
    UDID=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
data = json.load(sys.stdin)
for runtime in sorted(data["devices"]):
    for d in data["devices"][runtime]:
        if d["isAvailable"] and d["name"].startswith("iPhone"):
            print(d["udid"])
            sys.exit(0)
sys.exit("no available iPhone simulator")
')
    DEST="platform=iOS Simulator,id=$UDID"
fi

echo "==> Running Chess Reviewer tests on $DEST"
xcodebuild test \
    -project "$PROJECT" \
    -scheme "$SCHEME" \
    -destination "$DEST"