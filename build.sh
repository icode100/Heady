#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build dist
stage=$(mktemp -d .build/bundle.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT
app="$stage/Heady.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
swift build --disable-keychain --disable-netrc -c release --product Heady
bin="$(swift build --disable-keychain --disable-netrc -c release --show-bin-path)"
install -m 755 "$bin/Heady" "$app/Contents/MacOS/Heady"
strip -x "$app/Contents/MacOS/Heady"
cp Resources/Info.plist "$app/Contents/"
cp LICENSE "$app/Contents/Resources/LICENSE"
cp Resources/allowed_signers Resources/Budsy-LICENSE.txt Resources/BudsDeck-LICENSE.txt "$app/Contents/Resources/"
swift scripts/Icon.swift .build/Heady.iconset
iconutil -c icns .build/Heady.iconset -o "$app/Contents/Resources/Heady.icns"
plutil -lint "$app/Contents/Info.plist"
test "$(plutil -extract SUPublicEDKey raw "$app/Contents/Info.plist")" = "$(cat Resources/UpdatePublicEDKey.txt)"
scripts/embed-sparkle.sh "$app"
du -sh "$app"
if [[ -e dist/Heady.app ]]; then mv dist/Heady.app "$stage/previous.app"; fi
mv "$app" dist/Heady.app
if [[ "${1:-}" == --dmg ]]; then scripts/dmg.sh; fi
