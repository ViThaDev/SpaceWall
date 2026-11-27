#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION='3.7.3-319ed2c0-79128878'
CHECKSUM='019afdae4e2e2d0f3ac325fac8f7ba0af25dca70b9d157df7d60db88e0be8e5d'
ARCHIVE="$PWD/.cache/VLCKit-3.7.3.tar.xz"
if [[ -f Vendor/.vlckit-version && "$(cat Vendor/.vlckit-version)" == "$VERSION" && -f Vendor/VLCKit.framework/VLCKit ]]; then
    exit 0
fi
mkdir -p .cache Vendor Resources
if [[ ! -f "$ARCHIVE" ]]; then
    curl -L --fail --retry 3 -o "$ARCHIVE.part" "https://download.videolan.org/cocoapods/prod/VLCKit-$VERSION.tar.xz"
    mv "$ARCHIVE.part" "$ARCHIVE"
fi
ACTUAL="$(shasum -a 256 "$ARCHIVE" | awk '{print $1}')"
if [[ "$ACTUAL" != "$CHECKSUM" ]]; then
    echo 'VLCKit checksum mismatch. Remove the cached archive and retry.' >&2
    exit 1
fi
STAGING="$(mktemp -d "$PWD/.cache/vlc.XXXXXX")"
trap 'rm -rf "$STAGING"' EXIT
tar -xf "$ARCHIVE" -C "$STAGING" \
    'VLCKit - binary package/VLCKit.xcframework/macos-arm64_x86_64/VLCKit.framework' \
    'VLCKit - binary package/COPYING.txt'
ditto "$STAGING/VLCKit - binary package/VLCKit.xcframework/macos-arm64_x86_64/VLCKit.framework" Vendor/VLCKit.framework
cp "$STAGING/VLCKit - binary package/COPYING.txt" Resources/VLCKit-COPYING.txt
# The upstream macOS framework ships with an executable-relative install name.
# An rpath install name supports both SwiftPM tests and a self-contained .app.
install_name_tool -id '@rpath/VLCKit.framework/Versions/A/VLCKit' Vendor/VLCKit.framework/Versions/A/VLCKit
codesign --force --sign - Vendor/VLCKit.framework
printf '%s' "$VERSION" > Vendor/.vlckit-version
