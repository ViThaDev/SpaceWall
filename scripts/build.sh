#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIGURATION="${1:-release}"
if [[ "$CONFIGURATION" != release && "$CONFIGURATION" != debug ]]; then
    echo 'Usage: scripts/build.sh [release|debug]' >&2
    exit 1
fi
export CLANG_MODULE_CACHE_PATH="$PWD/.cache/clang"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.cache/swift"
BUILD_OPTIONS=(-debug-info-format dwarf)
if [[ "$CONFIGURATION" == release ]]; then
    # The local app does not ship a dSYM; avoiding its generation also keeps
    # SwiftPM from writing to a stale build artifact on restricted machines.
    BUILD_OPTIONS=(-debug-info-format none)
fi
scripts/bootstrap-vlc.sh
swift build --disable-sandbox --cache-path "$PWD/.cache/swiftpm" --configuration "$CONFIGURATION" "${BUILD_OPTIONS[@]}"
BIN_PATH="$(swift build --disable-sandbox --cache-path "$PWD/.cache/swiftpm" --configuration "$CONFIGURATION" "${BUILD_OPTIONS[@]}" --show-bin-path)"
APP="${SPACEWALL_APP_PATH:-$PWD/build/SpaceWall.app}"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Frameworks" "$APP/Contents/Resources"
cp "$BIN_PATH/SpaceWall" "$APP/Contents/MacOS/SpaceWall"
# The development rpath is for SwiftPM tests only; the app loads its own framework.
install_name_tool -delete_rpath "$PWD/Vendor" "$APP/Contents/MacOS/SpaceWall"
ditto Vendor/VLCKit.framework "$APP/Contents/Frameworks/VLCKit.framework"
cp Resources/Info.plist "$APP/Contents/Info.plist"
if [[ -n "${SPACEWALL_BUNDLE_ID:-}" ]]; then
    plutil -replace CFBundleIdentifier -string "$SPACEWALL_BUNDLE_ID" "$APP/Contents/Info.plist"
fi
cp Resources/VLCKit-COPYING.txt Resources/ThirdPartyNotices.md "$APP/Contents/Resources/"
cp Resources/SpaceWall.icns "$APP/Contents/Resources/SpaceWall.icns"
codesign --force --deep --sign - "$APP"
echo "Built $APP"
