#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tools=.build/dmg-tools
if [[ ! -x "$tools/bin/dmgbuild" ]]; then
    "${PYTHON:-python3}" -m venv "$tools"
    "$tools/bin/python" -m pip install --only-binary=:all: -r scripts/dmg-requirements.txt
fi
codesign --verify --strict dist/Heady.app
swift scripts/InstallerArt.swift .build
stage=$(mktemp -d .build/package.XXXXXXXX)
"$tools/bin/dmgbuild" -s scripts/dmg-settings.py Heady "$stage/Heady.dmg"
hdiutil verify "$stage/Heady.dmg" -quiet
mv "$stage/Heady.dmg" dist/Heady.dmg
rmdir "$stage"
du -h dist/Heady.dmg
