#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app="dist/Heady.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
swift build -c release --product Heady
bin="$(swift build -c release --show-bin-path)"
install -m 755 "$bin/Heady" "$app/Contents/MacOS/Heady"
strip -x "$app/Contents/MacOS/Heady"
cp Resources/Info.plist "$app/Contents/"
cp LICENSE "$app/Contents/Resources/LICENSE"
cp Resources/allowed_signers Resources/Budsy-LICENSE.txt Resources/BudsDeck-LICENSE.txt "$app/Contents/Resources/"
swift scripts/Icon.swift .build/Heady.iconset
iconutil -c icns .build/Heady.iconset -o "$app/Contents/Resources/Heady.icns"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign "${SIGNING_IDENTITY:--}" "$app"
codesign --verify --strict "$app"
du -sh "$app"
if [[ "${1:-}" == --dmg ]]; then scripts/dmg.sh; fi
