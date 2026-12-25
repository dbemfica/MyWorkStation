#!/bin/bash
# Gera o aplicativo localmente. A distribuição só recebe o pacote verificado.
set -euo pipefail
cd "$(dirname "$0")/.."
xcodegen generate --quiet
mkdir -p build
if ! xcodebuild -scheme MyWorkstation -configuration Release -destination 'platform=macOS' \
    -derivedDataPath build/DerivedData build > build/release.log 2>&1; then
    echo "Compilação falhou. Consulte build/release.log localmente." >&2
    exit 1
fi
app="build/DerivedData/Build/Products/Release/My Workstation.app"
python3 scripts/check-release.py "$app"
codesign --verify --deep --strict "$app"
mkdir -p build/Release
target="build/Release/My Workstation.app"
if [[ -e "$target" ]]; then
    mv "$target" "$(mktemp -d build/anterior.XXXXXX)/"
fi
ditto "$app" "$target"
echo "$target"
