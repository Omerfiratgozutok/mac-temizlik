#!/usr/bin/env bash
# Mac Temizlik.app paketini derler.
#   scripts/build-app.sh            → build/Mac Temizlik.app
#   scripts/build-app.sh --install  → ayrıca /Applications içine kopyalar
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --product MacTemizlik
BIN="$(swift build -c release --show-bin-path)/MacTemizlik"
APP="build/Mac Temizlik.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/MacTemizlik"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$APP" >/dev/null   # yerel imza (ad-hoc)
echo "Hazır: $APP"

if [[ "${1:-}" == "--install" ]]; then
  rm -rf "/Applications/Mac Temizlik.app"
  cp -R "$APP" /Applications/
  echo "Kuruldu: /Applications/Mac Temizlik.app"
fi
