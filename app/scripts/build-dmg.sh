#!/bin/bash
# Usage: bash app/scripts/build-dmg.sh arm64|x86_64 [X.Y.Z] [--skip-build]
set -euo pipefail
cd "$(dirname "$0")/.."
RELEASE_ARCH="${1:-$(uname -m)}"
RELEASE_VERSION="${2:-3.0.0}"
case "$RELEASE_ARCH" in arm64|x86_64) ;; *) echo "Expected arm64 or x86_64" >&2; exit 2 ;; esac
[[ "$RELEASE_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Version must be X.Y.Z" >&2; exit 2; }
if [[ "${3:-}" != "--skip-build" ]]; then
    [[ $# -le 2 ]] || { echo "Unknown argument" >&2; exit 2; }
    bash scripts/build-app.sh --arch "$RELEASE_ARCH" --version "$RELEASE_VERSION"
fi
[[ "$(lipo -archs Confution.app/Contents/MacOS/ConfutionApp)" == "$RELEASE_ARCH" ]]
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Confution.app/Contents/Info.plist)" == "$RELEASE_VERSION" ]]
codesign --verify --strict Confution.app
OUTPUT_DIRECTORY="$PWD/dist/$RELEASE_ARCH"
mkdir -p "$OUTPUT_DIRECTORY"
DMG_STAGE="$(mktemp -d "$OUTPUT_DIRECTORY/stage.XXXXXX")"
trap 'rm -rf "$DMG_STAGE"' EXIT
ditto Confution.app "$DMG_STAGE/Confution.app"
ln -s /Applications "$DMG_STAGE/Applications"
DMG_NAME="ZDCraftConfusion-$RELEASE_VERSION-macos-$RELEASE_ARCH.dmg"
hdiutil create -volname "ZDCraftConfusion $RELEASE_VERSION" -srcfolder "$DMG_STAGE" \
    -format UDZO -ov "$OUTPUT_DIRECTORY/$DMG_NAME"
hdiutil verify "$OUTPUT_DIRECTORY/$DMG_NAME"
(cd "$OUTPUT_DIRECTORY" && shasum -a 256 "$DMG_NAME" > "$DMG_NAME.sha256")
echo "Packaged $OUTPUT_DIRECTORY/$DMG_NAME"
