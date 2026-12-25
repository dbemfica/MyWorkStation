#!/bin/bash
# Ativa os hooks versionados em scripts/hooks (uma vez por clone).
cd "$(git rev-parse --show-toplevel)" || exit 1
git config core.hooksPath scripts/hooks
echo "Hooks ativados: scripts/hooks"
