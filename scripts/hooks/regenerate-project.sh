#!/bin/bash
# Regenera o projeto Xcode (ignorado pelo Git) para incluir arquivos novos trazidos por merge, checkout ou rebase.
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"
root="$(git rev-parse --show-toplevel)" || exit 0
cd "$root" || exit 0
[ -f project.yml ] || exit 0
if ! command -v xcodegen >/dev/null 2>&1; then
    echo "aviso: xcodegen não encontrado; rode 'xcodegen generate' manualmente." >&2
    exit 0
fi
xcodegen generate --quiet >/dev/null 2>&1 || echo "aviso: 'xcodegen generate' falhou." >&2
exit 0
