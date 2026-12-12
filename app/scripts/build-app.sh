#!/bin/bash
# Build the Swift package and wrap the executable in a minimal .app bundle
# at app/Confution.app (ad-hoc signed locally; not notarized).
set -euo pipefail
cd "$(dirname "$0")/.."

NATIVE_EXECUTABLE=""
BUILD_ARCH="$(uname -m)"
PRODUCT_VERSION="3.0.0"
while [[ $# -gt 0 ]]; do
    case "$1" in
        --package-existing) NATIVE_EXECUTABLE="${2:?Supply the already-built native executable}"; shift 2 ;;
        --arch) BUILD_ARCH="${2:?Supply arm64 or x86_64}"; shift 2 ;;
        --version) PRODUCT_VERSION="${2:?Supply a numeric version}"; shift 2 ;;
        *) echo "Unknown option: $1" >&2; exit 2 ;;
    esac
done
case "$BUILD_ARCH" in arm64|x86_64) ;; *) echo "Unsupported architecture: $BUILD_ARCH" >&2; exit 2 ;; esac
[[ "$PRODUCT_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Version must be X.Y.Z" >&2; exit 2; }
if [[ -z "$NATIVE_EXECUTABLE" ]]; then
    export CLANG_MODULE_CACHE_PATH="$PWD/.build/ModuleCache"
    export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/ModuleCache"
    BUILD_OPTIONS=(--configuration release -debug-info-format none --arch "$BUILD_ARCH" --scratch-path "$PWD/.build/release-$BUILD_ARCH"
                   --cache-path "$PWD/.build/swift-cache" --disable-sandbox)
    swift build "${BUILD_OPTIONS[@]}"
    BINARY_DIRECTORY="$(swift build "${BUILD_OPTIONS[@]}" --show-bin-path)"
    NATIVE_EXECUTABLE="$BINARY_DIRECTORY/ConfutionApp"
fi
test -x "$NATIVE_EXECUTABLE"
[[ "$(lipo -archs "$NATIVE_EXECUTABLE")" == "$BUILD_ARCH" ]] || { echo "Executable architecture mismatch" >&2; exit 1; }

APP="Confution.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$NATIVE_EXECUTABLE" "$APP/Contents/MacOS/ConfutionApp"
TOKENIZER_BUNDLE="$(dirname "$NATIVE_EXECUTABLE")/Confution_ConfutionApp.bundle"
cp -R "$TOKENIZER_BUNDLE" "$APP/Contents/Resources/"
chmod +x "$APP/Contents/MacOS/ConfutionApp"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>ConfutionApp</string>
    <key>CFBundleIdentifier</key>
    <string>com.zdcraft.workbench</string>
    <key>CFBundleName</key>
    <string>Code Workbench</string>
    <key>CFBundleDisplayName</key>
    <string>Code Workbench</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>3.0.0</string>
    <key>CFBundleVersion</key>
    <string>3.0.0</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $PRODUCT_VERSION" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $PRODUCT_VERSION" "$APP/Contents/Info.plist"

codesign --force --sign - "$APP"
codesign --verify --strict "$APP"
echo "Built $APP"
