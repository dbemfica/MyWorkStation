#!/bin/bash
# Assina o aplicativo e gera um DMG verificado, com o SHA-256 ao lado.
# Uso: scripts/package-dmg.sh [aplicativo] [pasta de saída]
#
# Sem variáveis, usa assinatura ad hoc e não notariza. Para distribuir com Developer ID, informe todas:
#   SIGN_IDENTITY      nome ou SHA-1 do certificado "Developer ID Application"
#   NOTARY_KEY_PATH    arquivo .p8 da chave do App Store Connect
#   NOTARY_KEY_ID      ID da chave
#   NOTARY_ISSUER_ID   ID do emissor
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
source_app="${1:-$root/build/Release/My Workstation.app}"
out="${2:-$root/build/dist}"

filled=0
for value in "${SIGN_IDENTITY:-}" "${NOTARY_KEY_PATH:-}" "${NOTARY_KEY_ID:-}" "${NOTARY_ISSUER_ID:-}"; do
    if [[ -n "$value" ]]; then filled=$((filled + 1)); fi
done
if [[ $filled -ne 0 && $filled -ne 4 ]]; then
    echo "Informe SIGN_IDENTITY, NOTARY_KEY_PATH, NOTARY_KEY_ID e NOTARY_ISSUER_ID juntas, ou nenhuma delas." >&2
    exit 1
fi
if [[ ! -d "$source_app" ]]; then
    echo "Aplicativo não encontrado. Rode scripts/build-release.sh antes." >&2
    exit 1
fi

work="$(mktemp -d)"
mount="$work/volume"
mounted=0
cleanup() {
    if [[ $mounted -eq 1 ]]; then hdiutil detach "$mount" -quiet || hdiutil detach "$mount" -force -quiet || return; fi
    rm -rf "$work"
}
trap cleanup EXIT

name="$(basename "$source_app")"
mkdir "$work/conteudo" "$mount"
app="$work/conteudo/$name"
ditto --noextattr --noqtn "$source_app" "$app"
ln -s /Applications "$work/conteudo/Applications"

# A assinatura da compilação local pode usar um certificado pessoal: aqui ela é sempre refeita, de dentro para fora.
if [[ $filled -eq 4 ]]; then
    sign=(codesign --force --timestamp --options runtime --sign "$SIGN_IDENTITY")
    app_options=(--entitlements "$root/Config/Distribution.entitlements")
else
    sign=(codesign --force --sign -)
    app_options=()
fi
if [[ -d "$app/Contents/Frameworks" ]]; then
    for item in "$app/Contents/Frameworks/"*; do
        # O Sparkle leva executáveis próprios, que a assinatura do framework não refaz.
        for nested in XPCServices/Installer.xpc XPCServices/Downloader.xpc Autoupdate Updater.app; do
            nested="$item/Versions/Current/$nested"
            if [[ -e "$nested" ]]; then "${sign[@]}" --preserve-metadata=entitlements "$nested"; fi
        done
        "${sign[@]}" "$item"
    done
fi
"${sign[@]}" ${app_options[@]+"${app_options[@]}"} "$app"

verify() {
    codesign --verify --deep --strict "$1"
    python3 "$root/scripts/check-release.py" "$1"
}
verify "$app"

version="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
file="MyWorkstation-$version.dmg"
image="$work/$file"
hdiutil create -quiet -volname "My Workstation" -srcfolder "$work/conteudo" -format UDZO "$image"

if [[ $filled -eq 4 ]]; then
    codesign --timestamp --sign "$SIGN_IDENTITY" "$image"
    xcrun notarytool submit "$image" --key "$NOTARY_KEY_PATH" --key-id "$NOTARY_KEY_ID" \
        --issuer "$NOTARY_ISSUER_ID" --wait --timeout 30m
    # Falha aqui se a Apple recusou o pacote.
    xcrun stapler staple "$image"
fi

# Confere o que a pessoa vai receber, não só a cópia usada para montar a imagem.
hdiutil attach "$image" -quiet -nobrowse -readonly -mountpoint "$mount"
mounted=1
verify "$mount/$name"
if [[ $filled -eq 4 ]]; then spctl --assess --type execute "$mount/$name"; fi
hdiutil detach "$mount" -quiet
mounted=0

mkdir -p "$out"
mv -f "$image" "$out/$file"
(cd "$out" && shasum -a 256 "$file" > "$file.sha256")
echo "$out/$file"
