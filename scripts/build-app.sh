#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
rtk proxy swift build -c release --product ConfutionApp
BIN="$(rtk proxy swift build -c release --show-bin-path)"
APP="$ROOT/dist/Confution.app"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN/ConfutionApp" "$APP/Contents/MacOS/ConfutionApp"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.confution.native</string>
<key>CFBundleName</key><string>Confution</string>
<key>CFBundleExecutable</key><string>ConfutionApp</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
/usr/bin/codesign --force --sign - "$APP"
rtk proxy bash "$ROOT/scripts/verify-app.sh"
