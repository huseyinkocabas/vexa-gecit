#!/bin/sh
# Windows paketini üretir: dist/Vexa-Gecit-<sürüm>-windows-x64.zip ve .sha256
# Mac'te de çalışır; program burada çalıştırılamaz, yalnızca dosyanın yapısı denetlenir.
set -e
cd "$(dirname "$0")/.."
surum=$(sed -n 's/.*<Version>\(.*\)<\/Version>.*/\1/p' Directory.Build.props)
mac=$(sed -n 's/.*AppVersion[^"]*"\([0-9.]*\)".*/\1/p' kaynak/Cekirdek/Temel/GecitInfo.cs)
[ "$surum" = "$mac" ] || { echo "Sürüm uyuşmuyor: Directory.Build.props $surum, GecitInfo $mac"; exit 1; }

sh betikler/test.sh
sh betikler/dotnet.sh publish kaynak/Uygulama/Uygulama.csproj -c Release -r win-x64 --self-contained \
  -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -o dist/cikti -v q
python3 -I betikler/paket-denetle.py dist/cikti/VexaGecit.exe
ad="Vexa-Gecit-$surum-windows-x64"
gecici=$(mktemp -d)
cp dist/cikti/VexaGecit.exe paket/BENIOKU.txt paket/UCUNCU-TARAF-LISANSLARI.txt "$gecici/"
cp ../LICENSE "$gecici/LICENSE.txt"
# Not Defteri için Windows satır sonları ve UTF-8 imi.
python3 -I - "$gecici" <<'P'
import pathlib, sys
for f in pathlib.Path(sys.argv[1]).glob("*.txt"):
    f.write_bytes(b"\xef\xbb\xbf" + f.read_text("utf-8-sig").replace("\r\n", "\n").replace("\n", "\r\n").encode())
P
python3 -I - "$gecici" "dist/$ad.zip" <<'P'
import pathlib, sys, zipfile
with zipfile.ZipFile(sys.argv[2], "w", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
    for f in sorted(pathlib.Path(sys.argv[1]).iterdir()): z.write(f, f.name)
P
rm -r "$gecici"
cd dist && shasum -a 256 "$ad.zip" > "$ad.sha256" && ls -lh "$ad.zip" && cat "$ad.sha256"
