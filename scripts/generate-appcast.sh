#!/bin/bash
# Produce an embedded, plain-text, signed appcast with no remote release notes.
set -euo pipefail
archive=${1:?Pass a packaged disk image}
notes=${2:?Pass the plain text summary for this build}
output=${3:?Pass the destination appcast.xml}
prefix=${4:?Pass the GitHub release download directory ending in /}
tools=.build/artifacts/sparkle/Sparkle/bin
account=app.heady.Headphones.sparkle
test -s "$archive" && test -s "$notes" && test "$(wc -c < "$notes")" -le 16384 || exit 1
test "$(stat -f %z "$archive")" -le 67108864 || exit 1
stage=$(mktemp -d .build/feed.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT
name=$(basename "$archive")
cp "$archive" "$stage/$name"
cp "$notes" "$stage/${name%.dmg}.txt"
if [[ "$prefix" == http://127.0.0.1:* && -n "${5:-}" ]]; then
    # Local integration fixture only. Never use or request the release key here.
    key=(--ed-key-file "$5")
else
    [[ "$prefix" == https://github.com/icode100/Heady/releases/download/*/ && $# -eq 4 ]] || exit 1
    key=(--account "$account")
fi
"$tools/generate_appcast" "${key[@]}" --maximum-deltas 0 --embed-release-notes \
    --download-url-prefix "$prefix" "$stage"
test -s "$stage/appcast.xml"
"$tools/sign_update" "${key[@]}" --verify "$stage/appcast.xml"
cp "$stage/appcast.xml" "$output"
