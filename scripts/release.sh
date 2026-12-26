#!/bin/bash
# Publica uma versão a partir da main local: sugere o número, mostra a descrição, cria a tag e a release.
# Uso: scripts/release.sh                      publica uma versão nova
#      scripts/release.sh --dry-run            só mostra a versão sugerida e a descrição
#      scripts/release.sh --finish v<versão>   retoma a release de uma tag já enviada
#
# O DMG e o appcast são gerados pelo release.yml, que a tag aciona. O script espera o rascunho,
# troca a descrição pela aprovada aqui e só publica com confirmação.
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"

plist=App/Resources/Info.plist
heading="## Novidades"
semver='^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$'

fail() { echo "$1" >&2; exit 1; }
confirm() {
    local answer
    read -r -p "$1 [s/N] " answer || return 1
    [[ "$answer" == [sS] || "$answer" == [sS][iI][mM] ]]
}

# Espera o rascunho do GitHub Actions, aplica a descrição guardada na tag e oferece a publicação.
finish() {
    local tag="$1" run="" draft notes header
    for _ in $(seq 1 30); do
        run="$(gh run list --workflow release.yml --event push --branch "$tag" --limit 1 \
            --json databaseId --jq '.[0].databaseId // empty')"
        [[ -z "$run" ]] || break
        sleep 5
    done
    [[ -n "$run" ]] || fail "O fluxo da tag $tag não apareceu. Confira em Actions e rode scripts/release.sh --finish $tag."
    echo "Gerando o DMG no GitHub Actions. Pode interromper e retomar com scripts/release.sh --finish $tag."
    gh run watch "$run" --exit-status --interval 30 ||
        fail "O fluxo não terminou com sucesso. Veja gh run view $run --log-failed e, depois, retome com scripts/release.sh --finish $tag."

    draft="$(gh release view "$tag" --json isDraft --jq .isDraft)"
    [[ "$draft" == true ]] || fail "A release $tag já está publicada."
    # Mantém os avisos do fluxo, como o de notarização, e troca só a lista de mudanças.
    header="$(gh release view "$tag" --json body --jq .body | tr -d '\r' |
        sed -e "/^## What's Changed/,\$d" -e "/^$heading/,\$d" -e '/^\*\*Full Changelog/,$d')"
    notes="$(git for-each-ref --format='%(contents:body)' "refs/tags/$tag")"
    [[ -n "$notes" ]] || fail "A tag $tag não tem descrição."
    printf '%s\n\n%s\n' "$header" "$notes" | gh release edit "$tag" --notes-file - > /dev/null

    echo
    gh release view "$tag"
    echo
    echo "Baixe e teste o DMG do rascunho antes de publicar."
    if confirm "Publicar $tag agora como a versão mais recente?"; then
        gh release edit "$tag" --draft=false --latest
    else
        echo "O rascunho foi mantido. Para publicar depois: gh release edit $tag --draft=false --latest"
    fi
}

dry_run=0
case "${1:-}" in
    "") ;;
    --dry-run) dry_run=1 ;;
    --finish)
        [[ "${2:-}" == v* ]] || fail "Informe a tag, como em: scripts/release.sh --finish v1.2.3"
        git rev-parse -q --verify "refs/tags/$2" > /dev/null || fail "A tag $2 não existe neste clone."
        finish "$2"
        exit ;;
    *) fail "Opção desconhecida: $1" ;;
esac

# Condições para publicar. Na simulação, elas só geram avisos.
problem() {
    if [[ $dry_run -eq 1 ]]; then echo "Aviso: $1" >&2; else fail "$1"; fi
}
for tool in gh xcodegen gitleaks; do
    command -v "$tool" > /dev/null || fail "Instale $tool com brew install $tool."
done
gh auth status > /dev/null 2>&1 || fail "Entre no GitHub com gh auth login."
git fetch --quiet --tags origin main
[[ "$(git branch --show-current)" == main ]] || problem "Mude para a branch main."
[[ -z "$(git status --porcelain)" ]] || problem "Há alterações sem commit na main."
git merge-base --is-ancestor origin/main HEAD || problem "A main local está atrás de origin/main. Atualize-a antes."
[[ "$(git config core.hooksPath || true)" == scripts/hooks ]] || problem "Rode scripts/install-hooks.sh."
if grep -Eq '^ +SUPublicEDKey: *(""|$)' project.yml; then
    problem "SUPublicEDKey está vazio em project.yml. Veja \"Chave das atualizações\" no README."
fi
if ! gh secret list --json name --jq '.[].name' | grep -x SPARKLE_PRIVATE_KEY > /dev/null; then
    problem "O segredo SPARKLE_PRIVATE_KEY não está cadastrado: o fluxo da tag falharia. Veja o README."
fi

# Número da versão, a partir da maior tag.
last="$(git tag --list 'v*' | sed 's/^v//' | grep -E "$semver" | sort -t. -k1,1n -k2,2n -k3,3n | tail -1 || true)"
base="${last:-0.0.0}"
IFS=. read -r major minor patch <<< "$base"
version="$major.$minor.$((patch + 1))"
echo "Última versão: ${last:-nenhuma}"
echo "Sugestão: $version (ou $major.$((minor + 1)).0 com novidades maiores, $((major + 1)).0.0 com mudança incompatível)"
if [[ $dry_run -eq 0 ]]; then
    read -r -p "Versão [$version]: " answer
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
while confirm "Editar a descrição?"; do
    ${EDITOR:-nano} "$notes"
    show
done
[[ "$(head -1 "$notes")" == "$heading" ]] || fail "Mantenha \"$heading\" na primeira linha da descrição."

echo "Commits que irão para o GitHub, além do commit da versão:"
git log --format='  %h %an <%ae> %s' origin/main..HEAD
confirm "Criar o commit e a tag $tag e enviar a main para o GitHub?" || fail "Cancelado. Nada foi alterado."

# Até o envio, qualquer falha desfaz o commit, a tag e a mudança de versão.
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
trap 'rm -rf "$work"' EXIT

git push --atomic origin main "refs/tags/$tag" ||
    fail "O envio falhou. O commit e a tag estão prontos. Rode: git push --atomic origin main refs/tags/$tag e, depois, scripts/release.sh --finish $tag"
finish "$tag"
