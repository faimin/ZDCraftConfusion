#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/dist/Confution.app"
test -x "$APP/Contents/MacOS/ConfutionApp"
/usr/bin/plutil -lint "$APP/Contents/Info.plist"
/usr/bin/codesign --verify "$APP"
