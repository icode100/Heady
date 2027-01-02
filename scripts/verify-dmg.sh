#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
hdiutil verify -quiet "$1"
mount=$(mktemp -d "$PWD/.build/mounted.XXXXXXXX")
hdiutil attach -quiet -nobrowse -noautoopen -readonly -mountpoint "$mount" "$1"
trap 'hdiutil detach -quiet "$mount" && rmdir "$mount"' EXIT
app="$mount/Heady.app"
test "$(readlink "$mount/Applications")" = /Applications
test -s "$mount/.background.tiff"
test -s "$mount/.DS_Store"
test -s "$app/Contents/Resources/Heady.icns"
codesign --verify --deep --strict "$app"
test -x "$app/Contents/Frameworks/Sparkle.framework/Autoupdate"
test -x "$app/Contents/Frameworks/Sparkle.framework/Updater.app/Contents/MacOS/Updater"
cmp .build/artifacts/sparkle/Sparkle/LICENSE "$app/Contents/Resources/Sparkle-LICENSE"
cmp Resources/Info.plist "$app/Contents/Info.plist"
cmp Resources/allowed_signers "$app/Contents/Resources/allowed_signers"
cmp LICENSE "$app/Contents/Resources/LICENSE"
for notice in Budsy-LICENSE.txt BudsDeck-LICENSE.txt; do
    cmp "Resources/$notice" "$app/Contents/Resources/$notice"
done
cmp dist/Heady.app/Contents/MacOS/Heady "$app/Contents/MacOS/Heady"
echo "Verified disk image, Applications link, artwork, licenses, signer and app."
