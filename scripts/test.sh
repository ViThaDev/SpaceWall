#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export CLANG_MODULE_CACHE_PATH="$PWD/.cache/clang"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.cache/swift"
scripts/bootstrap-vlc.sh
swift test --disable-sandbox --cache-path "$PWD/.cache/swiftpm"
