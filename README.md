<div align="center">

<img src="App/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-128.png" width="96" height="96" alt="Ícone do My Workstation" />

# My Workstation

**Todos os seus agentes de código, repositórios e tarefas em uma única janela nativa para macOS.**

Execute sessões com **Codex**, **Claude Code**, **GitHub Copilot**, **Google Antigravity** e **OpenCode** lado a lado com **GitHub**, **Azure DevOps**, **Microsoft Teams** e um cliente **Git completo** — usando as CLIs oficiais e os logins que você já tem no Mac.

[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-111111?style=flat-square&logo=apple&logoColor=white)](#instalar)
[![Swift 6](https://img.shields.io/badge/Swift-6-F05138?style=flat-square&logo=swift&logoColor=white)](#compilar)
[![Releases](https://img.shields.io/github/v/release/dbemfica/MyWorkStation?style=flat-square&label=release)](https://github.com/dbemfica/MyWorkStation/releases)
[![Licença MIT](https://img.shields.io/badge/licen%C3%A7a-MIT-blue?style=flat-square)](LICENSE)

[Instalar](#instalar) · [Recursos](#por-que-usar-o-my-workstation) · [Integrações](#integracoes-e-conectores) · [Segurança](#privacidade-e-seguranca) · [Compilar](#compilar)

</div>

---

<p align="center">
  <img src="docs/assets/demo.gif" alt="Demonstração do My Workstation alternando entre Dashboard, Diff lado a lado, Merge e Grafo Git" width="920" />
</p>

## Por que usar o My Workstation?

Alternar entre cinco terminais, abas do navegador, clientes de Git e quadros de tarefas quebra o foco. O **My Workstation** reúne todo o fluxo de engenharia em um app nativo feito em **Swift 6 + SwiftUI**, rápido, discreto e focado em privacidade.

- **Um lugar para todos os seus agentes:** abra sessões paralelas com os principais agentes de código do mercado, sem trocar de janela nem perder o contexto.
- **Zero duplicação de login:** reaproveite as CLIs oficiais já instaladas no seu Mac e a autenticação de cada uma. Todas as integrações são opcionais.
- **Várias contas do mesmo agente:** use, por exemplo, a conta pessoal e a da empresa no mesmo app, cada uma com login, cota e consumo separados. A conversa fica presa à conta em que começou e nunca muda de conta sozinha. [Veja como funciona](#multiplas-contas).
- **Do card ao código sem atrito:** puxe uma issue do GitHub ou um card do Azure Boards pelo menu `#`, refine os requisitos com o agente em modo de planejamento e só implemente depois da sua aprovação.
- **Git nativo e editável:** inspecione o grafo de commits, edite diffs hunk a hunk, resolva conflitos de merge em painéis e gerencie worktrees e stashes sem sair do app.
- **Controle real de uso e custos:** acompanhe cota, consumo, tokens, cache e custo estimado por dia, modelo e sessão com `⌘U`.
- **Privacidade por padrão:** credenciais do app ficam exclusivamente no Keychain do macOS, sem telemetria e sem buscas automáticas de atualização.

---

## Principais telas

| Dashboard unificado | Diff lado a lado editável |
| :---: | :---: |
| ![Dashboard do My Workstation com plano, revisões e entregas](docs/assets/dashboard-crop.png) | ![Editor de diff lado a lado do My Workstation](docs/assets/git-diff.png) |

| Resolução visual de conflitos | Grafo de commits e histórico |
| :---: | :---: |
| ![Resolução de merge em três painéis no My Workstation](docs/assets/git-merge.png) | ![Grafo de branches e detalhes de commit no My Workstation](docs/assets/git-graph.png) |

> *Capturas geradas com dados 100% sintéticos no modo simulado do app.*

---

## O que vem incluído

### 🤖 Sessões multi-agente em paralelo
- Conversas em streaming fluido com realce de código, anexos por arrastar e soltar e pré-visualização de imagens.
- **Ditado por voz local** usando o reconhecimento de fala da Apple no próprio Mac (o áudio é transcrito e descartado).
- Seção **Trabalhando** na barra lateral para acompanhar sessões em execução e tarefas em segundo plano sem perder o foco no que aguarda sua decisão.
- Cartões claros de aprovação e perguntas interativas antes que o agente faça alterações críticas.

<a id="multiplas-contas"></a>

### 👥 Várias contas do mesmo agente
Em **Configurações → Conectores**, clique em **Adicionar conta** para ter mais de uma conta no Claude Code, Codex, GitHub Copilot ou OpenCode. O login que já existe no Mac vira a conta **Principal**. O Google Antigravity aceita uma só, porque a CLI não separa os logins.

**Como a conta é escolhida**

| Situação | Conta usada |
| --- | --- |
| Conversa nova | A escolhida no seletor de modelos. Ao selecionar um agente, o app sugere a conta **Padrão** dele, definida em **Configurações → Conectores**, ou a **Principal** se nenhuma foi definida. |
| Conversa com turnos | A mesma do primeiro turno com aquele agente. Para usar outra, o app abre uma conversa nova, sem o histórico. |
| Execução em paralelo | A que a conversa já usa em cada agente. Para um agente novo, a padrão dele. |
| Conta desconectada, removida ou com o login trocado | Nenhuma. O envio é bloqueado, o texto é preservado e o app pede a sua ação. |

**Para quem desenvolve**

- `AgentAccountRef` identifica a conta pelo par agente e conta. Só o `ConnectorID` não basta.
- `AgentAccountBook` guarda o cadastro e a conta padrão de cada agente. `AgentAccountsController` resolve o conector, o estado e o bloqueio de cada conta.
- `SessionsController.preferredAccount(for:in:)` escolhe a conta sugerida, e `canSelect(_:_:)` impede mover uma conversa com turnos para outra conta do mesmo agente.
- `verifyLogin(_:)` confere o login antes de cada turno, nos agentes que informam a identidade.
- `AgentProfile` define as variáveis de ambiente que isolam a pasta de cada conta adicional, como `CLAUDE_CONFIG_DIR` e `CODEX_HOME`. A conta principal usa o perfil padrão da CLI, sem alterações.
- `AgentSwitchRuleTests` e `TurnLoginCheckTests` travam essas regras.

Veja o isolamento de cada CLI e os limites em [docs/contas-de-agentes.md](docs/contas-de-agentes.md).

### 📋 Dashboard unificado
- Visão centralizada do seu plano de trabalho, **Aguardando minha revisão** e **Entregas da semana anterior**.
- Suporta tags dos cards do Azure Boards, métricas clicáveis e atualização inteligente (o plano vale 15 minutos e o histórico da semana anterior vale 24 horas).
- Os dados pertencem à conta conectada: trocar de conta ou desconectar limpa tudo da memória e do cache local.

### 🧭 Refinamento de requisitos antes de executar
Escolha uma issue do GitHub ou um card do Azure Boards no menu `#` e selecione **Refinar antes de executar**:
1. O agente lê o card (título, descrição, critérios de aceite, comentários e lista de anexos) como dado de terceiros.
2. Analisa o projeto em modo de planejamento, tira dúvidas e entrega uma especificação estruturada.
3. A implementação só começa após **Aprovar e implementar**, com nova conferência de mudanças no card.
4. Opcionalmente, você pode publicar a especificação de volta no card original (**Atualizar card original**) revisando o diff antes.

Veja todos os detalhes e limites em [docs/refinamento-de-requisitos.md](docs/refinamento-de-requisitos.md).

### 🔀 Cliente Git completo embutido
- Grafo visual de branches e commits, histórico por arquivo e comparação entre branches.
- Editor de diff lado a lado/unificado com ações por hunk.
- Resolução visual de conflitos de merge em painéis.
- Gerenciamento de **stashes**, **worktrees** e remotos com barra de status sempre visível.

### 📥 Entrada (Inbox) e Uso (`⌘U`)
- Centralize menções, notificações e revisões pendentes de GitHub, Azure DevOps e Microsoft Teams.
- Acompanhe o consumo de tokens, cache e custo estimado por dia, modelo e sessão em um painel dedicado.
- Com várias contas, veja a cota e o consumo de cada uma em separado.

---

<a id="integracoes-e-conectores"></a>

## Integrações e conectores

Todas as integrações são **opcionais** e independentes. Claude Code, Codex, GitHub Copilot e OpenCode aceitam [várias contas](#multiplas-contas):

| Tipo | Conector | Como conecta |
| --- | --- | --- |
| Agente | **Codex (OpenAI)** | CLI oficial `codex app-server`, com login ChatGPT |
| Agente | **Claude Code (Anthropic)** | CLI oficial `claude` (`stream-json`), com login `claude.ai` |
| Agente | **GitHub Copilot** | GitHub Copilot CLI, com o login da própria CLI |
| Agente | **Google Antigravity** | CLI oficial `agy`, com login Google na própria CLI |
| Agente | **OpenCode** | CLI oficial `opencode`, com o provedor configurado na CLI |
| Serviço | **GitHub** | Repositórios, Issues, Pull Requests e Actions via `gh` |
| Serviço | **Azure DevOps** | Boards, Repos e Pipelines via API REST com PAT no Keychain |
| Serviço | **Microsoft Teams** | Menções, chats e canais via Microsoft Graph (MSAL) |

---

<a id="instalar"></a>

## Instalar

Requer **macOS 26** ou superior, em Mac com Apple Silicon ou Intel.

1. Baixe o arquivo `.dmg` mais recente em [Releases](https://github.com/dbemfica/MyWorkStation/releases).
2. Abra o DMG e arraste o **My Workstation** para **Applications**.
3. Abra o app.

> **Primeira abertura sem notarização:** se a versão não for notarizada pela Apple, a página da release avisa. Nesse caso, tente abrir o app uma vez e libere em **Ajustes do Sistema → Privacidade e Segurança → Abrir Mesmo Assim**.

Para conferir a integridade do download, baixe também o arquivo `.sha256` e execute na mesma pasta:

```bash
shasum -a 256 -c MyWorkstation-*.dmg.sha256
```

### Atualizar

Abra **Configurações → Aplicativo** e clique em **Buscar atualizações**. O app baixa e prepara a nova versão assinada; para concluir, clique em **Reiniciar e atualizar**. Nenhuma busca é feita sem o seu clique.

*As versões até a 0.1.1 não possuem esse recurso e precisam ser atualizadas manualmente pelo DMG.*

---

<a id="privacidade-e-seguranca"></a>

## Privacidade e segurança

O My Workstation foi desenhado para uso em repositório público e ambientes exigentes:

- **Credenciais exclusivamente no Keychain do macOS:** tokens e PATs gerenciados pelo app (como o do Azure DevOps) nunca vão para preferências, estado salvo, logs ou arquivos locais.
- **Login compartilhado preservado:** nas integrações via CLI, o app não copia nem persiste suas credenciais. Desconectar encerra apenas a integração local.
- **Contas isoladas:** cada conta adicional de um agente usa uma pasta de perfil própria, e a CLI administra o login. Se uma conta fica indisponível, nada é enviado por outra.
- **Rede e processos isolados:** requisições autenticadas validam o destino permitido, usam HTTPS sem cookies nem cache em disco e processos filhos passam por sanitização de ambiente.
- **Atualizações assinadas:** o `appcast.xml` e o DMG são verificados com assinatura Sparkle antes da extração.

Veja em [SECURITY.md](SECURITY.md) onde os dados locais ficam guardados e como relatar uma vulnerabilidade em privado.

---

<a id="compilar"></a>

## Compilar localmente

Requer **Xcode 27** e **XcodeGen**.

```bash
brew install xcodegen gitleaks
scripts/install-hooks.sh
scripts/build-release.sh
```

O app compilado fica em `build/Release/`. Para abrir no Xcode, rode `xcodegen generate` e abra `MyWorkstation.xcodeproj`.

As convenções de código, arquitetura, desempenho e testes estão documentadas em [AGENTS.md](AGENTS.md).

---

<details>
<summary><strong>Publicar uma nova versão (mantenedores)</strong></summary>

Com a chave das atualizações configurada e a branch `main` local limpa, execute:

```bash
scripts/release.sh
```

1. O script sugere a próxima versão a partir da última tag e mostra a descrição da release para edição.
2. Após a confirmação, atualiza `CFBundleShortVersionString` e `CFBundleVersion`, faz o commit e cria a tag.
3. O DMG e o `appcast.xml` são gerados neste Mac, a partir do commit da tag. Se algo falhar, o commit e a tag são desfeitos e nada vai para o GitHub. O macOS pode pedir acesso à chave do Sparkle: escolha **Permitir**.
4. O script envia a `main` e a tag e cria um **rascunho** em Releases com os arquivos.
5. Baixe o DMG do rascunho, teste e confirme a publicação marcando a versão como **Latest**.

Os testes rodam nos PRs; se algo entrou na `main` sem PR, rode `scripts/test.sh` antes.

| Comando | Uso |
| --- | --- |
| `scripts/release.sh --dry-run` | Só mostra a versão e a descrição |
| `scripts/release.sh --finish v<versão>` | Retoma uma tag já enviada usando o rascunho existente ou gerando os arquivos localmente |
| `scripts/release.sh --actions` | Gera o DMG no GitHub Actions pelo fluxo [release.yml](.github/workflows/release.yml) (combina com `--finish`) |

Para ensaiar sem criar uma versão, use `scripts/build-release.sh` e depois `scripts/package-dmg.sh`.

### Chave das atualizações

O app só instala atualizações assinadas com a chave do projeto. Configure uma única vez, depois de compilar:

1. Rode `build/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys`. A chave privada fica no seu Keychain e o comando exibe a chave pública.
2. Copie a chave pública para `SUPublicEDKey`, em `project.yml`, e rode `xcodegen generate`.
3. Exporte a chave privada com `-x` para fora do repositório, guarde em um gerenciador de senhas e apague o arquivo. Para `--actions`, cadastre o conteúdo em `SPARKLE_PRIVATE_KEY` no GitHub Actions.

Não perca essa chave: sem ela e sem um certificado Developer ID, apps já instalados deixam de aceitar atualizações.

### Assinar e notarizar

Sem certificado, o DMG sai com assinatura ad hoc (o macOS bloqueia a primeira abertura e volta a pedir acesso ao Keychain a cada versão). Com o Apple Developer Program, informe `SIGN_IDENTITY`, `NOTARY_KEY_PATH`, `NOTARY_KEY_ID` e `NOTARY_ISSUER_ID` ao `scripts/release.sh` (detalhes em `scripts/package-dmg.sh`).

Para `--actions`, cadastre os cinco segredos em **Settings → Secrets and variables → Actions**:

| Segredo | Conteúdo |
| --- | --- |
| `MACOS_CERTIFICATE_P12` | Certificado **Developer ID Application** com chave privada, exportado em `.p12` e em Base64 |
| `MACOS_CERTIFICATE_PASSWORD` | Senha do `.p12` |
| `NOTARY_KEY_P8` | Conteúdo do `.p8` de uma chave de equipe do App Store Connect |
| `NOTARY_KEY_ID` | ID dessa chave |
| `NOTARY_ISSUER_ID` | ID do emissor |

O nome do titular do certificado fica visível na assinatura do app.

</details>

---

## Licença

Distribuído sob a licença [MIT](LICENSE). Marcas e logotipos de terceiros não estão cobertos por ela, e o projeto não é afiliado às empresas citadas. Veja [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
