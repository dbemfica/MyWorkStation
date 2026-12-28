# Segurança do My Workstation

## Relatar uma vulnerabilidade

Use a opção **Report a vulnerability** na [área de segurança do GitHub](https://github.com/dbemfica/MyWorkStation/security) quando disponível. Se a opção estiver desativada, abra uma issue pedindo um canal privado de contato. Aguarde o contato antes de compartilhar detalhes técnicos.

Informe a versão do app e do macOS, o impacto e os passos para reproduzir com dados fictícios. Remova nomes de contas, caminhos pessoais e credenciais de imagens e diagnósticos. Nunca publique tokens, anexos, históricos de conversa ou arquivos de estado.

Se uma credencial tiver sido exposta, revogue-a no provedor e gere outra. Desconectar o Azure DevOps apaga a cópia da organização atual no Keychain deste Mac. O PAT continua válido no Azure até expirar ou ser revogado.

## Dados locais

O PAT do Azure DevOps é uma senha genérica no Keychain de login. O serviço é `local.myworkstation.app.azure-devops` e a conta é a URL da organização. Use o campo específico de PAT em Configurações. Evite colar segredos em conversas, comandos, URLs ou argumentos de servidores MCP.

Sessões, rascunhos, preferências, cache do Dashboard e anexos podem conter dados privados. Mantenha as pastas `~/Library/Application Support/local.myworkstation.app/` e `~/Library/Application Support/MyWorkstation/` fora de qualquer pacote de distribuição.

## Desenvolvimento e distribuição

1. Instale o XcodeGen e o Gitleaks com `brew install xcodegen gitleaks`. Execute `scripts/install-hooks.sh` uma vez por clone. O hook verifica as mudanças preparadas para o commit, inclusive o primeiro.
2. Confira a identidade do Git e os arquivos selecionados com `git diff --cached --name-only`. Use o endereço noreply do GitHub se quiser manter o e-mail privado.
3. Rode `python3 scripts/test-publication.py`, `python3 scripts/test-protected-files.py`, `python3 scripts/test-repository.py`, `python3 scripts/test-package-dmg.py` e `scripts/test.sh`. Após o primeiro commit, verifique o histórico com `gitleaks git --redact --config .gitleaks.toml --log-opts="--all"`.
4. Execute `scripts/build-release.sh`. O script verifica caminhos locais, indícios de segredos e a assinatura antes de copiar o aplicativo para `build/Release/`. Mantenha logs, símbolos de depuração, caches e dados de assinatura fora da distribuição.
5. Execute `scripts/package-dmg.sh` para gerar o DMG. Ele refaz a assinatura, para que um certificado pessoal de desenvolvimento nunca vá para o pacote, e verifica o conteúdo da imagem pronta. A publicação está em [Publicar uma versão](README.md#publicar-uma-versão).
6. Gere o `appcast.xml` com `scripts/generate-appcast.sh`, com a chave privada das atualizações pela entrada padrão. O `scripts/release.sh` faz os passos 4 a 6 e lê a chave do Keychain. O app recusa um appcast ou DMG que não tenha sido assinado com ela.
7. Guarde o certificado e a chave de notarização só nos segredos do GitHub Actions. O fluxo os importa para um Keychain temporário, depois dos testes e da compilação, e os apaga ao final.
