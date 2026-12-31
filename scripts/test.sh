#!/bin/bash
# Roda a suíte completa: tokens, pacote (domínio/aplicação/adaptadores) e app (unitários e e2e sem janela).
set -eo pipefail
cd "$(dirname "$0")/.."
# Os testes do app não podem tomar a tela, o mouse, o teclado ou a área de transferência de quem usa o Mac.
if grep -rnE 'XCUIApplication|CGEvent|NSPasteboard\.general|bundle\.ui-testing' AppTests project.yml; then
    echo "Teste que sequestra o computador: veja \"Testes e verificação\" em AGENTS.md." >&2
    exit 1
fi
python3 scripts/test-ci-workflows.py
python3 scripts/test-release.py
python3 design-system/gerar_tokens.py --check
python3 scripts/test-credential-storage.py
python3 scripts/test-check-translations.py
python3 scripts/check-translations.py
python3 scripts/test-model-picker-logos.py
python3 scripts/test-model-picker-desktop-icons.py
python3 scripts/test-model-picker-openai-mark.py
python3 scripts/test-model-picker-codex-agent-mark.py
python3 scripts/test-composer-codex-mark.py
(cd Packages/WorkstationCore && swift test)
xcodegen generate --quiet
mkdir -p build
log=build/test-app.log
status=0
xcodebuild -scheme MyWorkstation -destination 'platform=macOS' -derivedDataPath build/DerivedData test > "$log" 2>&1 || status=$?
grep -aE '^[✔✘]|^/.*error:|\*\* TEST (SUCCEEDED|FAILED)' "$log" || true
if [ "$status" -ne 0 ]; then echo "Testes do app falharam. Log completo: $log" >&2; fi
exit "$status"
