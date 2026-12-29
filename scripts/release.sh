#!/bin/bash
# Publica uma versão a partir da main local: sugere o número, mostra a descrição, cria a tag e a release.
# Uso: scripts/release.sh                      publica uma versão nova, gerada neste Mac
#      scripts/release.sh --dry-run            só mostra a versão sugerida e a descrição
#      scripts/release.sh --finish v<versão>   retoma a release de uma tag já enviada
#      scripts/release.sh --actions [...]      gera o DMG no GitHub Actions, em vez de neste Mac
#
# Uma versão nova só vai para o GitHub depois que o DMG e o appcast foram gerados e verificados aqui.
# A release começa como rascunho e só é publicada com confirmação, cujo default é sim.
# Em cada pergunta, [S/n] ou [s/N] mostra o default: Enter aceita a opção em maiúscula.
# Para assinar com Developer ID, informe as variáveis descritas em scripts/package-dmg.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"

plist=App/Resources/Info.plist
heading="## Novidades"
semver='^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$'

fail() { echo "$1" >&2; exit 1; }
# Uso: confirm "pergunta" s|n. O segundo argumento é o default, mostrado em maiúscula; Enter aceita o default.
confirm() {
    local answer default="$2" hint="[s/N]"
    if [[ "$default" == s ]]; then hint="[S/n]"; fi
    printf '%s %s ' "$1" "$hint" >&2
    read -r answer || return 1
    if [[ -z "$answer" ]]; then answer="$default"; fi
    [[ "$answer" == [sS] || "$answer" == [sS][iI][mM] ]]
}

# A chave privada das atualizações fica no Keychain, onde o generate_keys do Sparkle a guardou.
update_key=(security find-generic-password -s https://sparkle-project.org -a ed25519)
has_update_key() { "${update_key[@]}" > /dev/null 2>&1; }

# Compila a tag numa worktree temporária: nada do que está solto nesta pasta entra na versão.
# Os três arquivos da release ficam em build/dist/<tag>.
generate() (
    tag="$1"
    version="${tag#v}"
    dist="$PWD/build/dist/$tag"
    log="$PWD/build/release-$tag.log"
    has_update_key || fail "A chave das atualizações não está no Keychain deste Mac. Veja \"Chave das atualizações\" no README."
    mkdir -p .worktrees build/dist
    source="$(mktemp -d "$PWD/.worktrees/versao-$tag.XXXXXX")"
    clean() {
        local status=$?
        if [[ $status -ne 0 && -f "$source/build/release.log" ]]; then
            cp "$source/build/release.log" "$log"
            echo "Log da compilação: $log" >&2
        fi
        git worktree remove --force "$source" > /dev/null 2>&1 || rm -rf "$source"
        git worktree prune
    }
    trap clean EXIT
    git worktree add --quiet --detach "$source" "refs/tags/$tag"
    [[ "$(plutil -extract CFBundleShortVersionString raw "$source/App/Resources/Info.plist")" == "$version" ]] ||
        fail "A tag $tag não corresponde à versão do app."

    echo "Gerando $tag neste Mac. A compilação leva alguns minutos."
    "$source/scripts/build-release.sh"
    "$source/scripts/package-dmg.sh"
    echo "Assinando o appcast. Se o macOS pedir acesso à chave do Sparkle, escolha Permitir."
    "${update_key[@]}" -w | "$source/scripts/generate-appcast.sh"

    [[ "$(ls -A "$source/build/dist" | LC_ALL=C sort)" == "$(expected_assets "$version")" ]] ||
        fail "A geração não produziu exatamente o DMG, o SHA-256 e o appcast.xml."
    (cd "$source/build/dist" && shasum -a 256 -c "MyWorkstation-$version.dmg.sha256" > /dev/null)
    rm -rf "$dist"
    mv "$source/build/dist" "$dist"
)

expected_assets() { printf '%s\n' "MyWorkstation-$1.dmg" "MyWorkstation-$1.dmg.sha256" appcast.xml; }

# Situação da release no GitHub: missing, published, partial ou complete. Falha se o GitHub não responder.
release_state() {
    local tag="$1" draft assets
    draft="$(gh release list --limit 1000 --json tagName,isDraft --jq ".[] | select(.tagName == \"$tag\") | .isDraft")" || return 1
    case "$draft" in
        "") echo missing ;;
        false) echo published ;;
        true)
            assets="$(gh release view "$tag" --json assets --jq '.assets[] | select(.state == "uploaded") | .name')" || return 1
            if [[ "$(LC_ALL=C sort <<< "$assets")" == "$(expected_assets "${tag#v}")" ]]; then
                echo complete
            else
                echo partial
            fi ;;
        *) fail "Há mais de uma release para $tag. Apague os rascunhos repetidos no GitHub." ;;
    esac
}

active_run() {
    gh run list --workflow release.yml --branch "$1" --limit 20 --json databaseId,status \
        --jq 'map(select(.status != "completed")) | .[0].databaseId // empty'
}

# Cria o rascunho com os arquivos gerados aqui, ou troca todos os de um rascunho incompleto.
upload() {
    local tag="$1" state="$2" notes asset assets files=() name
    while IFS= read -r name; do files+=("build/dist/$tag/$name"); done < <(expected_assets "${tag#v}")
    notes="Requer macOS 26 ou mais novo."
    if [[ -z "${SIGN_IDENTITY:-}" ]]; then
        notes+=$'\n\nEsta versão não é notarizada pela Apple. Na primeira abertura, use **Ajustes do Sistema → Privacidade e Segurança → Abrir Mesmo Assim**.'
    fi
    if [[ "$state" == missing ]]; then
        gh release create "$tag" "${files[@]}" --verify-tag --draft --title "My Workstation $tag" --notes "$notes"
        return
    fi
    # O DMG muda a cada geração. Apagar antes evita misturar arquivos de gerações diferentes.
    assets="$(gh release view "$tag" --json assets --jq '.assets[].name')"
    while IFS= read -r asset; do
        if [[ -n "$asset" ]]; then gh release delete-asset "$tag" "$asset" --yes; fi
    done <<< "$assets"
    printf '%s\n' "$notes" | gh release edit "$tag" --notes-file - > /dev/null
    gh release upload "$tag" "${files[@]}"
}

# Aciona o fluxo na tag, ou acompanha o que já estiver em andamento.
run_actions() {
    local tag="$1" run previous
    run="$(active_run "$tag")"
    if [[ -z "$run" ]]; then
        previous="$(gh run list --workflow release.yml --branch "$tag" --limit 20 --json databaseId --jq 'map(.databaseId) | max // 0')"
        gh workflow run release.yml --ref "$tag"
        for _ in $(seq 1 30); do
            run="$(gh run list --workflow release.yml --branch "$tag" --limit 20 --json databaseId \
                --jq "map(.databaseId | select(. > $previous)) | max // empty")"
            [[ -z "$run" ]] || break
            sleep 5
        done
    fi
    [[ -n "$run" ]] || fail "O fluxo da tag $tag não apareceu. Confira em Actions e rode scripts/release.sh --actions --finish $tag."
    echo "Gerando o DMG no GitHub Actions. Pode interromper e retomar com scripts/release.sh --actions --finish $tag."
    gh run watch "$run" --exit-status --interval 30 ||
        fail "O fluxo não terminou com sucesso. Veja gh run view $run. Para gerar neste Mac: scripts/release.sh --finish $tag."
}

# Leva a tag já enviada até o rascunho completo, aplica a descrição guardada nela e oferece a publicação.
# Com "generated" no segundo argumento, usa os arquivos que acabaram de ser gerados aqui.
finish() {
    local tag="$1" generated="${2:-}" state run remote notes header
    remote="$(git ls-remote origin "refs/tags/$tag" | cut -f1)"
    [[ -n "$remote" && "$remote" == "$(git rev-parse "refs/tags/$tag")" ]] ||
        fail "A tag $tag não está em origin ou é diferente da local."
    state="$(release_state "$tag")" || fail "Não foi possível consultar as releases no GitHub."
    [[ "$state" != published ]] || fail "A release $tag já está publicada."
    if [[ "$state" != complete ]]; then
        if [[ $actions -eq 1 ]]; then
            [[ "$state" == missing ]] || fail "O rascunho de $tag está incompleto. Rode scripts/release.sh --finish $tag para refazê-lo neste Mac."
            run_actions "$tag"
        else
            run="$(active_run "$tag")"
            [[ -z "$run" ]] || fail "O GitHub Actions já está gerando $tag. Cancele com gh run cancel $run ou acompanhe com scripts/release.sh --actions --finish $tag."
            if [[ "$generated" != generated ]]; then generate "$tag"; fi
            upload "$tag" "$state"
        fi
    fi

    # Mantém os avisos do rascunho, como o de notarização, e troca só a lista de mudanças.
    header="$(gh release view "$tag" --json body --jq .body | tr -d '\r' |
        sed -e "/^## What's Changed/,\$d" -e "/^$heading/,\$d" -e '/^\*\*Full Changelog/,$d')"
    notes="$(git for-each-ref --format='%(contents:body)' "refs/tags/$tag")"
    [[ -n "$notes" ]] || fail "A tag $tag não tem descrição."
    printf '%s\n\n%s\n' "$header" "$notes" | gh release edit "$tag" --notes-file - > /dev/null

    echo
    gh release view "$tag"
    echo
    echo "Baixe e teste o DMG do rascunho antes de publicar."
    if confirm "Publicar $tag agora como a versão mais recente?" s; then
        gh release edit "$tag" --draft=false --latest
    else
        echo "O rascunho foi mantido. Para publicar depois: scripts/release.sh --finish $tag"
    fi
}

dry_run=0
actions=0
pending=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --dry-run) dry_run=1 ;;
        --actions) actions=1 ;;
        --finish)
            pending="${2:-}"
            [[ "$pending" == v* && "${pending#v}" =~ $semver ]] || fail "Informe a tag, como em: scripts/release.sh --finish v1.2.3"
            shift ;;
        *) fail "Opção desconhecida: $1" ;;
    esac
    shift
done
[[ $dry_run -eq 0 || -z "$pending" ]] || fail "Use --dry-run ou --finish, não os dois."

for tool in gh xcodegen gitleaks; do
    command -v "$tool" > /dev/null || fail "Instale $tool com brew install $tool."
done
gh auth status > /dev/null 2>&1 || fail "Entre no GitHub com gh auth login."

if [[ -n "$pending" ]]; then
    git rev-parse -q --verify "refs/tags/$pending" > /dev/null || fail "A tag $pending não existe neste clone."
    finish "$pending"
    exit
fi

# Condições para publicar. Na simulação, elas só geram avisos.
problem() {
    if [[ $dry_run -eq 1 ]]; then echo "Aviso: $1" >&2; else fail "$1"; fi
}
git fetch --quiet --tags origin main
[[ "$(git branch --show-current)" == main ]] || problem "Mude para a branch main."
[[ -z "$(git status --porcelain)" ]] || problem "Há alterações sem commit na main."
git merge-base --is-ancestor origin/main HEAD || problem "A main local está atrás de origin/main. Atualize-a antes."
[[ "$(git config core.hooksPath || true)" == scripts/hooks ]] || problem "Rode scripts/install-hooks.sh."
if grep -Eq '^ +SUPublicEDKey: *(""|$)' project.yml; then
    problem "SUPublicEDKey está vazio em project.yml. Veja \"Chave das atualizações\" no README."
fi
if [[ $actions -eq 0 ]]; then
    has_update_key || problem "A chave das atualizações não está no Keychain deste Mac. Veja \"Chave das atualizações\" no README."
elif ! gh secret list --json name --jq '.[].name' | grep -x SPARKLE_PRIVATE_KEY > /dev/null; then
    problem "O segredo SPARKLE_PRIVATE_KEY não está cadastrado: o fluxo falharia. Veja o README."
fi

# Número da versão, a partir da maior tag.
last="$(git tag --list 'v*' | sed 's/^v//' | grep -E "$semver" | sort -t. -k1,1n -k2,2n -k3,3n | tail -1 || true)"
base="${last:-0.0.0}"
IFS=. read -r major minor patch <<< "$base"
version="$major.$minor.$((patch + 1))"
echo "Última versão: ${last:-nenhuma}"
echo "Sugestão: $version (ou $major.$((minor + 1)).0 com novidades maiores, $((major + 1)).0.0 com mudança incompatível)"
if [[ $dry_run -eq 0 ]]; then
    printf 'Versão [%s]: ' "$version" >&2
    read -r answer
    version="${answer:-$version}"
    version="${version#v}"
fi
[[ "$version" =~ $semver ]] || fail "Use o formato 1.2.3."
highest="$(printf '%s\n%s\n' "$base" "$version" | sort -t. -k1,1n -k2,2n -k3,3n | tail -1)"
[[ "$version" != "$base" && "$highest" == "$version" ]] || fail "A versão precisa ser maior que $base."
tag="v$version"

# Descrição da release, com os commits desde a última tag.
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
notes="$work/descricao.md"
range=HEAD
if [[ -n "$last" ]]; then range="v$last..HEAD"; fi
changes="$(git log --no-merges --reverse --format='* %s' "$range")"
[[ -n "$changes" ]] || fail "Não há commits novos desde v$base."
{
    printf '%s\n\n%s\n' "$heading" "$changes"
    if [[ -n "$last" ]]; then
        printf '\n**Todas as mudanças**: %s/compare/v%s...%s\n' \
            "$(gh repo view --json url --jq .url)" "$last" "$tag"
    fi
} > "$notes"

show() { printf '\n----- Descrição de %s -----\n' "$tag"; cat "$notes"; printf -- '-----\n\n'; }
show
if [[ $dry_run -eq 1 ]]; then
    echo "Simulação: nada foi alterado."
    exit
fi
while confirm "Editar a descrição?" n; do
    ${EDITOR:-nano} "$notes"
    show
done
[[ "$(head -1 "$notes")" == "$heading" ]] || fail "Mantenha \"$heading\" na primeira linha da descrição."

echo "Commits que irão para o GitHub, além do commit da versão:"
git log --format='  %h %an <%ae> %s' origin/main..HEAD
if [[ $actions -eq 1 ]]; then
    question="Criar o commit e a tag $tag e enviar a main para o GitHub?"
else
    question="Criar o commit e a tag $tag, gerar o DMG neste Mac e, se der certo, enviar a main para o GitHub?"
fi
confirm "$question" n || fail "Cancelado. Nada foi alterado."

# Até o envio, qualquer falha, inclusive na geração do DMG, desfaz o commit, a tag e a mudança de versão.
start="$(git rev-parse HEAD)"
undo() {
    git tag -d "$tag" > /dev/null 2>&1 || true
    git reset -q --soft "$start"
    git restore --staged --worktree -- project.yml "$plist"
    rm -rf "$work"
    echo "A versão foi desfeita. Nada foi enviado." >&2
}
git rev-parse -q --verify "refs/tags/$tag" > /dev/null && fail "A tag $tag já existe."
trap undo EXIT
build="$(sed -nE 's/^ +CFBundleVersion: "([0-9]+)"$/\1/p' project.yml)"
[[ -n "$build" ]] || fail "CFBundleVersion não encontrado em project.yml."
sed -i '' -E \
    -e "s/^( +CFBundleShortVersionString: )\"[^\"]+\"$/\1\"$version\"/" \
    -e "s/^( +CFBundleVersion: )\"[^\"]+\"$/\1\"$((build + 1))\"/" project.yml
xcodegen generate --quiet
[[ "$(plutil -extract CFBundleShortVersionString raw "$plist")" == "$version" ]] ||
    fail "O Info.plist não recebeu a versão $version."
[[ "$(plutil -extract CFBundleVersion raw "$plist")" == "$((build + 1))" ]] ||
    fail "O Info.plist não recebeu o CFBundleVersion $((build + 1))."
git add project.yml "$plist"
git commit --quiet -m "chore(versão): atualiza o app para $version"
{ printf 'My Workstation %s\n\n' "$tag"; cat "$notes"; } | git tag -a "$tag" --cleanup=verbatim -F -
gitleaks git --redact --no-banner --config .gitleaks.toml --log-opts="--all"
if [[ $actions -eq 0 ]]; then generate "$tag"; fi
trap 'rm -rf "$work"' EXIT

resume="scripts/release.sh --finish $tag"
if [[ $actions -eq 1 ]]; then resume="scripts/release.sh --actions --finish $tag"; fi
git push --atomic origin main "refs/tags/$tag" ||
    fail "O envio falhou. O commit e a tag estão prontos. Rode: git push --atomic origin main refs/tags/$tag e, depois, $resume"
finish "$tag" generated
