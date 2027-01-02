#!/bin/bash
# Embed Sparkle in a newly staged arm64 app, then sign from the inside out.
set -euo pipefail
app=${1:?Pass a staged app bundle}
src=.build/artifacts/sparkle/Sparkle
framework="$app/Contents/Frameworks/Sparkle.framework"
test -f "$app/Contents/Info.plist" && test ! -e "$framework" || exit 1
mkdir -p "$app/Contents/Frameworks" "$app/Contents/Resources"
ditto "$src/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework" "$framework"
cp "$src/LICENSE" "$app/Contents/Resources/Sparkle-LICENSE"
core="$framework/Versions/B"
# Heady is unsandboxed. The two optional sandbox-specific services aren't needed.
rm -rf "$core/XPCServices" "$framework/XPCServices"
for executable in "$core/Sparkle" "$core/Autoupdate" "$core/Updater.app/Contents/MacOS/Updater"; do
    lipo "$executable" -thin arm64 -output "$executable.arm64"
    mv "$executable.arm64" "$executable"
done
identity=${SIGNING_IDENTITY:--}
options=(--force --sign "$identity")
if [[ "$identity" != - ]]; then options+=(--options runtime --timestamp); fi
for target in "$core/Autoupdate" "$core/Updater.app" "$framework" "$app"; do
    codesign "${options[@]}" "$target"
done
codesign --verify --deep --strict "$app"
