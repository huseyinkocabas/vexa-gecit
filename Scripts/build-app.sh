#!/bin/bash
# Builds build/Vexa Geçit.app (release, ad-hoc signed) plus a zip, a dmg and one SHA-256
# file for both. Default is a Universal 2 build (arm64 + x86_64); its files go to
# "dist/Vexa Geçit <version>/", the folder to upload to a GitHub release, and nothing else.
# A quicker local build (GECIT_ARCH=arm64 bash Scripts/build-app.sh) goes to
# dist/yerel-<arch>/ instead, so it can't be mistaken for a release file.
# Ad-hoc signing is for local use only; it is NOT Developer ID signing or notarization.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="$(sed -n 's/.*appVersion = "\(.*\)".*/\1/p' Sources/GecitCore/Constants.swift)"
BUILD="$(date +%Y%m%d%H%M)"
APP="build/Vexa Geçit.app"

case "${GECIT_ARCH:-universal}" in
  universal) ARCH_FLAGS=(--arch arm64 --arch x86_64); ARCH_LABEL="universal" ;;
  arm64)     ARCH_FLAGS=(--arch arm64);               ARCH_LABEL="arm64" ;;
  x86_64)    ARCH_FLAGS=(--arch x86_64);              ARCH_LABEL="x86_64" ;;
  *) echo "GECIT_ARCH universal, arm64 veya x86_64 olmalı" >&2; exit 1 ;;
esac

echo "==> Derleniyor (release, $ARCH_LABEL) v$VERSION"
swift build -c release "${ARCH_FLAGS[@]}" --product Gecit
swift build -c release "${ARCH_FLAGS[@]}" --product gecit-engine
swift build -c release "${ARCH_FLAGS[@]}" --product gecit-helper
BIN="$(swift build -c release "${ARCH_FLAGS[@]}" --show-bin-path)"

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

echo "==> Mimariler: $(lipo -archs "$APP/Contents/MacOS/Gecit")"

# Yayın klasöründe yalnızca bu sürümün yüklenecek üç dosyası bulunur.
if [[ "$ARCH_LABEL" == "universal" ]]; then
  OUT="dist/Vexa Geçit $VERSION"
else
  OUT="dist/yerel-$ARCH_LABEL"
fi
mkdir -p "$OUT"
NAME="Vexa-Gecit-$VERSION-$ARCH_LABEL"
ZIP="$OUT/$NAME.zip"
DMG="$OUT/$NAME.dmg"
SUMS="$OUT/$NAME.sha256"
rm -f "$ZIP" "$DMG" "$SUMS"
ditto -c -k --keepParent "$APP" "$ZIP"

echo "==> Disk görüntüsü oluşturuluyor: $DMG"
STAGE="build/dmg-icerik"
rm -rf "$STAGE"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/Vexa Geçit.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "Vexa Geçit $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null
rm -rf "$STAGE"
hdiutil verify "$DMG" >/dev/null

# Dosya adlarıyla yazılır; indiren kişi aynı klasörde `shasum -a 256 -c <dosya>.sha256` çalıştırır.
(cd "$OUT" && shasum -a 256 "$NAME.zip" "$NAME.dmg") | tee "$SUMS"
echo "==> Tamam: $APP"
echo "==> Yayın dosyaları: $OUT/"
if ! grep -q 'releasesRepository = "[^"]' Sources/GecitCore/Constants.swift; then
  echo "==> Uyarı: Gecit.releasesRepository boş; bu paketin güncelleme denetimi kapalı." >&2
fi
