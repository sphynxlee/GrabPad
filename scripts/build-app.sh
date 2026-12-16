#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product GrabPad
APP="build/GrabPad.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
BIN=".build/release/GrabPad"
if [[ ! -f "$BIN" ]]; then
  BIN="$(find .build -type f -path '*/release/GrabPad' ! -path '*.dSYM/*' | head -n 1)"
fi
cp "$BIN" "$APP/Contents/MacOS/GrabPad"
cp Support/Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"
echo "Built $(pwd)/$APP"
