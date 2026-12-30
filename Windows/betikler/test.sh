#!/bin/sh
# Testler: sh betikler/test.sh         (yerel, internetsiz)
#          sh betikler/test.sh --ag    (gerçek Discord ve Roblox sunucularına karşı)
cd "$(dirname "$0")/.." || exit 1
sh betikler/dotnet.sh build testler/Testler.csproj -v q --nologo || exit 1
DOTNET_ROOT="$PWD/.araclar/dotnet" testler/bin/Debug/net10.0/Gecit.Testler "$@"
