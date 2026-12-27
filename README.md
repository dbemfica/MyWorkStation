# My Workstation

App nativo para macOS que reúne agentes de código e serviços de trabalho numa só janela: sessões com Codex, Claude Code, GitHub Copilot, Antigravity e OpenCode, mais GitHub, Azure DevOps e Microsoft Teams.

O app usa as CLIs oficiais já instaladas no Mac e o login de cada uma. Todas as integrações são opcionais.

## Instalar

Requer macOS 26 ou mais novo, em Mac com Apple Silicon ou Intel.

1. Baixe o arquivo `.dmg` em [Releases](https://github.com/dbemfica/MyWorkStation/releases).
2. Abra o DMG e arraste o **My Workstation** para **Applications**.
3. Abra o app.

Se a versão não for notarizada pela Apple, o macOS bloqueia a primeira abertura. A página da versão informa quando isso acontece. Para liberar, tente abrir o app uma vez e use **Ajustes do Sistema → Privacidade e Segurança → Abrir Mesmo Assim**.

Para conferir o download, baixe também o arquivo `.sha256` e rode na mesma pasta:

```bash
shasum -a 256 -c MyWorkstation-*.dmg.sha256
```

## Atualizar

Abra **Configurações → Aplicativo** e clique em **Buscar atualizações**. O app baixa e prepara a versão nova; para concluir, clique em **Reiniciar e atualizar**. Nenhuma busca é feita sem o seu clique. As versões até a 0.1.1 não têm esse recurso e precisam ser atualizadas pelo DMG.

## Compilar

Requer Xcode 27 e XcodeGen.

```bash
brew install xcodegen gitleaks
scripts/install-hooks.sh
scripts/build-release.sh
```

O app fica em `build/Release/`. Para trabalhar no Xcode, rode `xcodegen generate` e abra `MyWorkstation.xcodeproj`. As convenções do código e dos testes estão em [AGENTS.md](AGENTS.md).

## Publicar uma versão

Com a [chave das atualizações](#chave-das-atualizações) configurada e a `main` local limpa, rode:

```bash
scripts/release.sh
```

1. O script sugere a próxima versão a partir da última tag e mostra a descrição da release, que você pode editar.
2. Depois da sua confirmação, ele atualiza `CFBundleShortVersionString` e `CFBundleVersion`, faz o commit, cria a tag e envia tudo ao GitHub.
3. A tag aciona o fluxo [release.yml](.github/workflows/release.yml), que compila, gera o DMG e o `appcast.xml` e cria um **rascunho** em Releases, sem rodar os testes. Eles rodam nos PRs; se algo entrou na `main` sem PR, rode `scripts/test.sh` antes. O script espera e aplica a descrição aprovada.
4. Baixe o DMG do rascunho, teste e confirme a publicação. O app só encontra a versão depois disso, e ela precisa estar marcada como a mais recente (**Latest**).

Use `scripts/release.sh --dry-run` para só ver a versão e a descrição. Se interromper a espera, retome com `scripts/release.sh --finish v<versão>`.

Para ensaiar sem criar uma versão, execute o fluxo manualmente em **Actions**: o DMG fica como artefato da execução. No Mac, use `scripts/build-release.sh` e depois `scripts/package-dmg.sh`.

### Chave das atualizações

O app só instala atualizações assinadas com a chave do projeto. Configure uma única vez, depois de compilar:

1. Rode `build/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys`. A chave privada fica no seu Keychain, e o comando mostra a chave pública.
2. Copie a chave pública para `SUPublicEDKey`, em `project.yml`, e rode `xcodegen generate`.
3. Exporte a chave privada com a opção `-x` para um arquivo fora do repositório, cadastre o conteúdo no segredo `SPARKLE_PRIVATE_KEY` do GitHub Actions, guarde uma cópia num gerenciador de senhas e apague o arquivo.

Não perca essa chave: sem ela e sem um certificado Developer ID, os apps já instalados não aceitam mais atualizações.

### Assinar e notarizar

Sem os segredos abaixo, o DMG sai com assinatura ad hoc. O macOS bloqueia a primeira abertura e volta a pedir acesso ao Keychain a cada versão. Com o Apple Developer Program, cadastre os cinco em **Settings → Secrets and variables → Actions**:

| Segredo | Conteúdo |
| --- | --- |
| `MACOS_CERTIFICATE_P12` | Certificado **Developer ID Application** com a chave privada, exportado em `.p12` e convertido em Base64 |
| `MACOS_CERTIFICATE_PASSWORD` | Senha do `.p12` |
| `NOTARY_KEY_P8` | Conteúdo do arquivo `.p8` de uma chave de equipe do App Store Connect |
| `NOTARY_KEY_ID` | ID dessa chave |
| `NOTARY_ISSUER_ID` | ID do emissor |

O nome do titular do certificado fica visível na assinatura do app.

## Refinar um card antes de executar

Escolha uma issue do GitHub ou um card do Azure Boards no menu `#` e use **Refinar antes de executar**: o agente prepara uma especificação e só implementa depois da sua aprovação. Veja [como funciona e quais são os limites](docs/refinamento-de-requisitos.md).

## Privacidade e segurança

Credenciais ficam no Keychain ou no login de cada ferramenta. Veja em [SECURITY.md](SECURITY.md) onde os dados locais são guardados e como relatar uma vulnerabilidade.

## Licença

[MIT](LICENSE). Marcas e logotipos de terceiros não estão cobertos por ela, e o projeto não é afiliado às empresas citadas. Veja [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
