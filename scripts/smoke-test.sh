#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export CLANG_MODULE_CACHE_PATH="$PWD/.cache/clang"
VLC='/Applications/VLC.app/Contents/MacOS/VLC'
if [[ ! -x "$VLC" ]]; then
    echo 'Install VLC in /Applications to generate the MKV, AVI and WebM test fixtures.' >&2
    exit 1
fi
SMOKE_APP="$PWD/build/SpaceWall-Smoke.app"
SPACEWALL_APP_PATH="$SMOKE_APP" SPACEWALL_BUNDLE_ID=app.spacewall.mac.desktopsmoke scripts/build.sh debug
FIXTURES="$PWD/build/fixtures"
mkdir -p "$FIXTURES"
if [[ "${SPACEWALL_REUSE_FIXTURES:-0}" != 1 ]]; then
    swift scripts/MakeTestVideos.swift "$FIXTURES"
    "$VLC" --ignore-config -I dummy --no-audio --no-video --sout "#standard{access=file,mux=mkv,dst=$FIXTURES/Orbit.mkv}" --play-and-exit "$FIXTURES/Aurora Drift.mp4"
    "$VLC" --ignore-config -I dummy --no-audio --no-video --sout "#standard{access=file,mux=avi,dst=$FIXTURES/Motion.avi}" --play-and-exit "$FIXTURES/Aurora Drift.mp4"
    "$VLC" --ignore-config -I dummy --no-audio --no-video --sout "#transcode{vcodec=VP80,vb=1600}:standard{access=file,mux=webm,dst=$FIXTURES/Nebula.webm}" --play-and-exit "$FIXTURES/Aurora Drift.mp4"
fi
TEST_LIBRARY="$(mktemp -d "$PWD/build/smoke-library.XXXXXX")"
SPACEWALL_DATA_DIR="$TEST_LIBRARY" SPACEWALL_FIXTURE_DIR="$FIXTURES" \
    "$SMOKE_APP/Contents/MacOS/SpaceWall" --smoke-test
SPACEWALL_DATA_DIR="$TEST_LIBRARY" SPACEWALL_FIXTURE_DIR="$FIXTURES" \
    "$SMOKE_APP/Contents/MacOS/SpaceWall" --restore-smoke-test
python3 - "$FIXTURES/smoke-results.json" "$FIXTURES/relaunch-results.json" <<'PY'
import json, sys
checks = {}
for filename in sys.argv[1:]:
    with open(filename) as handle:
        checks.update(json.load(handle))
failed = [name for name, passed in checks.items() if not passed]
if failed:
    raise SystemExit('Failed: ' + ', '.join(failed))
print(f'All {len(checks)} app checks passed.')
PY
