#!/bin/bash
# Builds the test copy of Song Map and runs it against a cloned music folder.
# The copy is named SongMapSelfTest so its settings never reach the real app's (local.songmap).
set -uo pipefail
cd "$(dirname "$0")" || exit 1

. ./sdk.sh
swift build -c release --product SongMap --scratch-path .build-selftest -Xswiftc -DSELFTEST 2>&1 | grep -E 'error|Build comp' || true
[ -x .build-selftest/release/SongMap ] || { echo "build failed"; exit 1; }

BIN=.build-selftest/SongMapSelfTest
cp .build-selftest/release/SongMap "$BIN"

# A clone takes no extra disk space. The real music folder is never touched.
TEST_HOME="$PWD/.build-selftest/home"
rm -rf "$TEST_HOME"; mkdir -p "$TEST_HOME/Library/Application Support"
cp -Rc ~/Music "$TEST_HOME/Music" 2>/dev/null
cp -Rc ~/Library/"Application Support"/SongMap "$TEST_HOME/Library/Application Support/SongMap" 2>/dev/null
LAST=$(find "$TEST_HOME/Music" -maxdepth 1 -name '*.flac' -o -maxdepth 1 -name '*.mp3' -o -maxdepth 1 -name '*.m4a' | sort | head -1)

SHOTS="${SHOTS:-$PWD/.build-selftest/pictures}"
mkdir -p "$SHOTS"

# 300 s limit: perl's alarm kills the test if it hangs.
CFFIXED_USER_HOME="$TEST_HOME" SHOTS="$SHOTS" \
  perl -e 'alarm 300; exec @ARGV' "$BIN" -mute YES -last "$LAST"
status=$?

defaults delete SongMapSelfTest 2>/dev/null || true
exit $status
