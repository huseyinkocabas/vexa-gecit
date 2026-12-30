#!/bin/sh
# Bütün ekranları örnek durumlarla PNG'ye çizer: sh betikler/onizleme.sh <hedef klasör>
cd "$(dirname "$0")/.." || exit 1
sh betikler/dotnet.sh build kaynak/Uygulama/Uygulama.csproj -v q 2>&1 | grep -E "error|warn" | sed 's/ \[.*//;s/.*kaynak//' | sort -u
DOTNET_ROOT="$PWD/.araclar/dotnet" kaynak/Uygulama/bin/Debug/net10.0/VexaGecit --onizleme "$1"
