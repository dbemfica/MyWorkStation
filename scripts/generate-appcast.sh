#!/bin/bash
# Gera o appcast.xml assinado que o app consulta em Configurações → Aplicativo.
# Uso: scripts/generate-appcast.sh [pasta com o DMG] < chave privada
#
# A chave privada EdDSA entra só pela entrada padrão: nunca em argumento, arquivo ou log.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
dist="$(cd "${1:-$root/build/dist}" && pwd)"
tool="$root/build/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_appcast"

fail() { echo "$1" >&2; exit 1; }

IFS= read -r key || true
[[ -n "${key:-}" ]] || fail "Informe a chave privada do Sparkle pela entrada padrão."
[[ -x "$tool" ]] || fail "Ferramenta do Sparkle não encontrada. Rode scripts/build-release.sh antes."
images=("$dist"/MyWorkstation-*.dmg)
[[ ${#images[@]} -eq 1 && -f "${images[0]}" ]] || fail "A pasta precisa ter exatamente um DMG do app."
image="${images[0]}"

work="$(mktemp -d)"
mount="$work/volume"
mounted=0
cleanup() {
    if [[ $mounted -eq 1 ]]; then hdiutil detach "$mount" -quiet || hdiutil detach "$mount" -force -quiet || return; fi
    rm -rf "$work"
}
trap cleanup EXIT
mkdir "$mount" "$work/dmg"

# A versão e a chave pública vêm do app que a pessoa vai receber.
hdiutil attach "$image" -quiet -nobrowse -readonly -mountpoint "$mount"
mounted=1
apps=("$mount"/*.app)
info="${apps[0]}/Contents/Info.plist"
version="$(plutil -extract CFBundleShortVersionString raw "$info")"
public="$(plutil -extract SUPublicEDKey raw "$info" 2>/dev/null || true)"
hdiutil detach "$mount" -quiet
mounted=0
[[ -n "$public" ]] || fail "O app não tem SUPublicEDKey: preencha a chave pública em project.yml."

cp "$image" "$work/dmg/"
# A saída da ferramenta fica oculta para nunca levar a chave ao log.
if ! printf '%s' "$key" | "$tool" --ed-key-file - --maximum-deltas 0 \
    --download-url-prefix "https://github.com/dbemfica/MyWorkStation/releases/download/v$version/" \
    -o "$work/appcast.xml" "$work/dmg" > /dev/null 2>&1; then
    fail "O Sparkle não conseguiu gerar o appcast. Confira a chave privada."
fi
unset key
xcrun swift "$root/scripts/verify-appcast.swift" "$work/appcast.xml" "$image" "$public"
mv -f "$work/appcast.xml" "$dist/appcast.xml"
echo "$dist/appcast.xml"
