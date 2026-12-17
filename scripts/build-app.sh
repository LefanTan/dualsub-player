#!/bin/bash
# Builds "DualSub Player.app" (Release, arm64), ad-hoc signs it and installs it
# into ~/Applications. Generates the dictionary first if it is missing.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
APP_NAME="DualSub Player"
DIST="$ROOT/dist"
APP="$DIST/$APP_NAME.app"

[ -f Resources/jmdict.sqlite ] || python3 scripts/build-dict.py
[ -f Resources/AppIcon.icns ] || swift scripts/make-icon.swift

swift build -c release --arch arm64
BIN="$(swift build -c release --arch arm64 --show-bin-path)/DualSubPlayer"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/DualSubPlayer"
cp Resources/jmdict.sqlite Resources/jlpt.tsv "$APP/Contents/Resources/"
cp Resources/Info.plist "$APP/Contents/Info.plist"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"
codesign --force --sign - --timestamp=none "$APP"
codesign --verify --verbose "$APP"

if [ "${INSTALL:-1}" = "1" ]; then
  mkdir -p "$HOME/Applications"
  rm -rf "$HOME/Applications/$APP_NAME.app"
  cp -R "$APP" "$HOME/Applications/"
  echo "Installed $HOME/Applications/$APP_NAME.app"
fi
