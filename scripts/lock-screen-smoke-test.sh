#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ ! -f build/fixtures/Aurora\ Drift.mp4 || ! -f build/fixtures/Nebula.webm ]]; then
    echo 'Run scripts/smoke-test.sh first to create the video fixtures.' >&2
    exit 1
fi
LOCK_TEST_APP="$PWD/build/SpaceWall-Lock-Smoke.app"
SPACEWALL_APP_PATH="$LOCK_TEST_APP" SPACEWALL_BUNDLE_ID=app.spacewall.mac.locksmoke scripts/build.sh debug
TEST_LIBRARY="$(mktemp -d "$PWD/build/lock-screen-test.XXXXXX")"
SPACEWALL_DATA_DIR="$TEST_LIBRARY" SPACEWALL_FIXTURE_DIR="$PWD/build/fixtures" SPACEWALL_LOCK_TEST_DURATION=8 \
    "$LOCK_TEST_APP/Contents/MacOS/SpaceWall" --lock-screen-smoke-test
python3 - "$PWD/build/fixtures" <<'PY'
import hashlib, json, pathlib, sys
root = pathlib.Path(sys.argv[1])
checks = json.loads((root / 'lock-screen-results.json').read_text())
quit_fixture = json.loads((root / 'lock-screen-quit-fixture.json').read_text())
target = pathlib.Path(quit_fixture['target'])
record = json.loads(pathlib.Path(quit_fixture['record']).read_text())
checks['AppDelegate Quit restores original before exit'] = hashlib.sha256(target.read_bytes()).hexdigest() == quit_fixture['originalChecksum'] and record['phase'] == 'restored'
(root / 'lock-screen-results.json').write_text(json.dumps(checks, indent=2, sort_keys=True))
failed = [name for name, passed in checks.items() if not passed]
if failed:
    raise SystemExit('Failed: ' + ', '.join(failed))
print(f'All {len(checks)} lock-screen preparation and recovery checks passed. No real system wallpaper files changed.')
PY
