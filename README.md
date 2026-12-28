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
2. Depois da sua confirmação, ele atualiza `CFBundleShortVersionString` e `CFBundleVersion`, faz o commit e cria a tag.
3. O DMG e o `appcast.xml` são gerados neste Mac, a partir do commit da tag. Se algo falhar, o commit e a tag são desfeitos e nada vai para o GitHub. O macOS pode pedir acesso à chave do Sparkle: escolha **Permitir**. Com **Sempre Permitir**, outros processos poderiam lê-la sem aviso.
4. O script envia a `main` e a tag e cria um **rascunho** em Releases com os arquivos.
5. Baixe o DMG do rascunho, teste e confirme a publicação. O app só encontra a versão depois disso, e ela precisa estar marcada como a mais recente (**Latest**).

Os testes não rodam nesse processo. Eles rodam nos PRs; se algo entrou na `main` sem PR, rode `scripts/test.sh` antes.

| Comando | Uso |
| --- | --- |
| `scripts/release.sh --dry-run` | Só mostra a versão e a descrição |
| `scripts/release.sh --finish v<versão>` | Retoma uma tag já enviada: usa o rascunho completo, se houver, ou gera os arquivos neste Mac |
| `scripts/release.sh --actions` | Gera o DMG no GitHub Actions, pelo fluxo [release.yml](.github/workflows/release.yml). Combina com `--finish` |

Para ensaiar sem criar uma versão, use `scripts/build-release.sh` e depois `scripts/package-dmg.sh`. No GitHub, execute o fluxo manualmente em **Actions**: o DMG fica como artefato da execução.

### Chave das atualizações

O app só instala atualizações assinadas com a chave do projeto. Configure uma única vez, depois de compilar:

1. Rode `build/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys`. A chave privada fica no seu Keychain, e o comando mostra a chave pública.
2. Copie a chave pública para `SUPublicEDKey`, em `project.yml`, e rode `xcodegen generate`.
3. Exporte a chave privada com a opção `-x` para um arquivo fora do repositório, guarde uma cópia num gerenciador de senhas e apague o arquivo. Para usar `--actions`, cadastre antes o conteúdo no segredo `SPARKLE_PRIVATE_KEY` do GitHub Actions.

Não perca essa chave: sem ela e sem um certificado Developer ID, os apps já instalados não aceitam mais atualizações.

### Assinar e notarizar

Sem um certificado, o DMG sai com assinatura ad hoc. O macOS bloqueia a primeira abertura e volta a pedir acesso ao Keychain a cada versão. Com o Apple Developer Program, informe ao `scripts/release.sh` as variáveis `SIGN_IDENTITY`, `NOTARY_KEY_PATH`, `NOTARY_KEY_ID` e `NOTARY_ISSUER_ID`, descritas em `scripts/package-dmg.sh`. O certificado fica no Keychain do Mac, e o arquivo `.p8`, fora do repositório.

Para `--actions`, cadastre os cinco segredos em **Settings → Secrets and variables → Actions**:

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
