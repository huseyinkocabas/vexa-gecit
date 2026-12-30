#!/bin/sh
# Projenin kendi klasöründeki .NET SDK'yı çalıştırır; sisteme hiçbir şey kurmaz.
# Kullanım: sh betikler/dotnet.sh build ...
kok=$(cd "$(dirname "$0")/.." && pwd)
export DOTNET_ROOT="$kok/.araclar/dotnet"
export DOTNET_CLI_HOME="$kok/.araclar/ev"
export NUGET_PACKAGES="$kok/.araclar/nuget"
export DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_NOLOGO=1 DOTNET_GENERATE_ASPNET_CERTIFICATE=false
export AVALONIA_TELEMETRY_OPTOUT=1
exec "$DOTNET_ROOT/dotnet" "$@"
