#!/bin/bash
# Builds build/Geçit.app (arm64, release, ad-hoc signed) and dist/Gecit-<version>.zip.
# Ad-hoc signing is for local use only; it is NOT Developer ID signing or notarization.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="$(sed -n 's/.*appVersion = "\(.*\)".*/\1/p' Sources/GecitCore/Constants.swift)"
BUILD="$(date +%Y%m%d%H%M)"
APP="build/Geçit.app"

echo "==> Derleniyor (release, arm64) v$VERSION"
swift build -c release --arch arm64 --product Gecit
swift build -c release --arch arm64 --product gecit-engine
swift build -c release --arch arm64 --product gecit-helper
BIN="$(swift build -c release --arch arm64 --show-bin-path)"

echo "==> Paket oluşturuluyor: $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/Gecit" "$BIN/gecit-engine" "$BIN/gecit-helper" "$APP/Contents/MacOS/"
# Distinct process name: leftover-engine cleanup must never kill Roblox's direct relay.
cp "$BIN/gecit-engine" "$APP/Contents/MacOS/gecit-roblox-bridge"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" Packaging/Info.plist > "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist" >/dev/null

ICONSET="build/AppIcon.iconset"
rm -rf "$ICONSET"
swift Scripts/make-icon.swift "$ICONSET"
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET"

# Vexa Media imzası (koyu/açık tema logoları).
for f in Packaging/Marka/vexa-logo-*; do
  [[ -f "$f" ]] && cp "$f" "$APP/Contents/Resources/"
done
for f in THIRD-PARTY-NOTICES README.md; do
  [[ -f "$f" ]] && cp "$f" "$APP/Contents/Resources/"
done

echo "==> Ad-hoc imzalanıyor"
codesign --force --sign - --options runtime --identifier com.huseyinkocabas.gecit.engine "$APP/Contents/MacOS/gecit-engine"
codesign --force --sign - --options runtime --identifier com.huseyinkocabas.gecit.roblox-bridge "$APP/Contents/MacOS/gecit-roblox-bridge"
codesign --force --sign - --options runtime --identifier com.huseyinkocabas.gecit.helper "$APP/Contents/MacOS/gecit-helper"
codesign --force --sign - --options runtime "$APP"
codesign --verify --deep --strict "$APP"

mkdir -p dist
ZIP="dist/Gecit-$VERSION-arm64.zip"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
shasum -a 256 "$ZIP" | tee "$ZIP.sha256"
echo "==> Tamam: $APP"
