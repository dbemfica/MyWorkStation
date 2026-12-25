# Instruções do projeto

## Worktrees

- Crie uma worktree Git com uma branch própria para cada nova demanda, antes de editar qualquer arquivo. Todas as worktrees devem ficar dentro da pasta `.worktrees/` na raiz do projeto (ex.: `.worktrees/<nome-da-demanda>`). Faça as alterações e execute as verificações nessa worktree.

## Desenvolvimento orientado por testes (TDD)

- Para toda implementação ou correção, comece escrevendo um teste automatizado que descreva o comportamento esperado. Execute-o e confirme que ele falha pelo motivo esperado antes de alterar o código de produção.
- Faça a menor alteração necessária para o teste passar. Depois, refatore conforme necessário e execute os testes relevantes novamente.
- Preserve os testes existentes. Antes de editar, remover, desabilitar ou substituir qualquer teste existente, apresente a justificativa e aguarde autorização explícita do usuário.

## Encerramento da demanda

- Ao concluir as alterações e as verificações, resuma o resultado e pergunte ao usuário se prefere abrir um pull request (PR) ou fazer o merge na branch `main` local.
- Aguarde a escolha explícita do usuário antes de abrir o PR ou fazer o merge.

## Segurança e dados sensíveis

O repositório é público: tudo que entra num commit enviado deve ser tratado como exposto para sempre, mesmo que seja apagado depois. Estas regras valem para código, testes, documentação, imagens, mensagens de commit, issues e pull requests.

### O que nunca entra no repositório

- Chaves, tokens, PATs, senhas, certificados, perfis de assinatura e arquivos `.env`, nem em exemplos, comentários ou código desativado.
- Dados reais de pessoas, empresas ou clientes: e-mails, organizações, projetos, repositórios privados, IPs, hosts internos e caminhos pessoais, como a pasta de usuário do Mac.
- Estado do app (`state.json`, `dashboard.json`, anexos), logs, `build/` e capturas de tela com conteúdo real.
- Em testes e amostras, use valores claramente fictícios, como `pessoa@exemplo.test` e `https://dev.azure.com/exemplo`. Nunca copie uma resposta real de um serviço para `Fixtures/` sem trocar todos os dados.

### Credenciais no código

- Uma credencial informada pela pessoa fica só no Keychain, por meio do `SecretStore`, e vinculada ao destino a que pertence. O PAT do Azure DevOps usa a URL da organização como conta: trocar de organização nunca o envia a outra.
- Credencial nunca vai para preferências, estado salvo, cache, logs, mensagens de erro, URLs ou argumentos de processo. Na tela, use `SecretField`, que não mostra o valor salvo.
- Requisições com credencial usam HTTPS, o cabeçalho `Authorization` e `URLSessionHTTPClient.isolated()`, que não segue redirecionamentos nem grava cookies ou cache. Valide o endereço antes de enviar.
- Processos filhos recebem o ambiente filtrado por `EnvironmentSanitizer`. Textos de erro ou diagnóstico vindos de fora passam por `DiagnosticRedactor`.
- Um novo formato de credencial entra no `DiagnosticRedactor` e, se a regra padrão do Gitleaks não o reconhecer, em `.gitleaks.toml` e `scripts/check-release.py`. Uma nova variável de ambiente sensível entra no `EnvironmentSanitizer`.
- Toda integração que guarda ou envia credencial precisa de testes que provem que ela não aparece no estado salvo, em erros nem em outro destino. Siga `ConnectorSecretTests`, `AzureDevOpsSecretTests` e `PublicationPrivacyTests`.

### Antes de cada commit e envio

- Confirme que `git config core.hooksPath` responde `scripts/hooks`. Se não, rode `scripts/install-hooks.sh`. O hook `pre-commit` barra segredos reconhecidos e arquivos protegidos.
- Confira o autor com `git var GIT_AUTHOR_IDENT`. Não use e-mail de trabalho: ele fica público no histórico.
- Leia `git diff --cached`. As ferramentas não reconhecem nomes de empresas, projetos ou pessoas.
- Não use `git commit --no-verify` nem `git add -f` em arquivo ignorado.
- Não enfraqueça `.gitignore`, `.gitleaks.toml`, os hooks, `scripts/check-release.py` nem `.github/workflows/security.yml` para fazer uma verificação passar. Uma exceção nova exige autorização explícita do usuário e deve se limitar a um valor fictício em um arquivo.
- Ao mexer nessas proteções, rode `python3 scripts/test-publication.py`, `python3 scripts/test-protected-files.py` e `python3 scripts/test-repository.py`.

### Distribuição e GitHub Actions

- Publique o app somente a partir de `scripts/build-release.sh` e `scripts/package-dmg.sh`, que recusam caminhos locais e credenciais. Não distribua compilações antigas ou de Debug.
- Nos fluxos, leia segredos só de `secrets`, na etapa que precisa deles, e nunca os imprima. Mantenha as permissões mínimas e as actions fixadas pelo SHA do commit. Não execute código de pull requests de terceiros com acesso a segredos.

### Se algo vazar

1. Pare e avise o usuário, sem repetir o valor na conversa, em logs ou em issues.
2. Peça a revogação da credencial no provedor **antes** de limpar o repositório. Apagar o arquivo ou reescrever o histórico não desfaz a exposição.
3. Só reescreva o histórico ou force um envio com autorização explícita do usuário.
4. Corrija a causa e acrescente um teste ou uma regra que barre a repetição.

Vulnerabilidades são relatadas pelo canal privado descrito em [SECURITY.md](SECURITY.md), nunca em issue pública com detalhes.

## Estrutura do projeto

O My Workstation é um app nativo para macOS 26, escrito em Swift 6 com SwiftUI e apoio de AppKit. O `project.yml` define o projeto Xcode via XcodeGen e referencia o pacote local `Packages/WorkstationCore`.

| Caminho | Responsabilidade |
| --- | --- |
| `App/MyWorkstationApp.swift` | Ponto de entrada (`@main`), janela e injeção do `AppModel` no ambiente SwiftUI. É o único arquivo de `App/` fora do alvo de testes: não coloque lógica nele. |
| `App/WorkstationCommands.swift` | Comandos da barra de menus. |
| `App/Composition/` | `AppComposition` monta as dependências. `AppModel` coordena a apresentação, os controladores e a persistência. |
| `App/Features/` | Views agrupadas por funcionalidade, como sessões, conversa, compositor, configurações e áreas de trabalho. |
| `App/DesignSystem/` e `design-system/` | Componentes e estilos compartilhados. `design-system/tokens.json` é a fonte dos tokens. Use `design-system/gerar_tokens.py` para regenerar `design-system/generated/WorkstationTokens.swift`. |
| `Packages/WorkstationCore/Sources/Domain/` | Tipos de domínio, identificadores, sessões e erros normalizados. Mantenha esta camada independente de UI, rede, processos e SDKs de fornecedores. |
| `Packages/WorkstationCore/Sources/Application/` | Casos de uso, controladores e protocolos que definem as portas de integração. Depende de `Domain`. |
| `Packages/WorkstationCore/Sources/Adapters/` | Implementações das portas para CLIs, HTTP, persistência JSON, reconhecimento de voz e integrações simuladas. Depende de `Application` e `Domain`. |
| `Packages/WorkstationCore/Sources/TestSupport/` e `Packages/WorkstationCore/Tests/` | Fakes compartilhados e testes do pacote por camada. |
| `AppTests/Unit/` | Testes unitários do app: `AppModel`, teclas do compositor e controles AppKit. |
| `AppTests/E2E/` | Testes e2e dentro do processo, sem janela visível. O suporte fica em `AppTests/E2E/Support/HeadlessApp.swift`. |

## Lista de sessões

- Na sidebar, a sessão em execução (`running`), solta ou de projeto, fica na seção "Trabalhando", na parte inferior. Isso também vale com busca ou filtro.
- A sessão só sobe quando aguarda ação do usuário, como uma aprovação, ou quando termina, falha ou é pausada. Soltas e de projeto dividem a mesma lista, sem agrupamento.
- A regra fica em `SessionOrganizer`, no `Domain`. Não a duplique nas views.

## Conectores

- Um conector integra um agente ou serviço externo. O protocolo `WorkstationConnector`, definido em `Sources/Application/Connector.swift` no pacote, cobre pré-requisitos, estado, conexão, reconexão, desconexão e disponibilidade de capacidades.
- `ConnectorDescriptor` declara identidade estável, tipo (`agent` ou `service`), capacidades e contribuições opcionais ao trilho. `CapabilityStatus` expressa o resultado em execução (`available`, `absent` ou `failed`). Preserve essa distinção ao tratar falhas.
- Implemente apenas as portas que a integração oferece. `Ports.swift` define `AgentRuntimePort`, que transmite eventos normalizados do turno. `WorkPorts.swift` contém portas para itens de trabalho, repositórios, pull requests, automações e Entrada. `MessagingPorts.swift` define a porta de mensagens. `ConnectorConfigurable` expõe campos de configuração local sem segredos. Uma credencial informada pela pessoa usa um campo `secret` e `ConnectorSecretsConfigurable`, que a grava no `SecretStore` (Keychain; `InMemorySecretStore` nos testes), nunca nas preferências.
- Coloque a implementação na pasta do provedor em `Sources/Adapters/`, mantenha o descritor oficial em `Sources/Adapters/Connectors/Descriptors.swift` e registre a instância em `App/Composition/AppComposition.swift`. O `ConnectorRegistry` valida os IDs e os metadados das contribuições. Reutilize os transportes e executores de `Sources/Adapters/Process/` quando aplicável.
- `ConnectorsController` coordena a conexão e as capacidades por conector. `RailComposer` monta o trilho com Dashboard, Agentes, Entrada e Configurações entre os destinos nativos e inclui contribuições de conectores habilitados com conexão estabelecida, respeitando capacidades ausentes. Para uma contribuição com tela própria, associe seu ID à view em `App/Features/Contributed/ContributedViews.swift`.
- Nos adaptadores, converta respostas e falhas do provedor para os tipos do projeto. Use o fluxo oficial de autenticação e mantenha credenciais fora das preferências e do estado persistido. Desconectar no app encerra a integração local e preserva o login compartilhado da ferramenta.

## Dashboard

- `DashboardController` guarda uma cópia por conector e decide quando consultar o serviço. A tela lê só `summary` e nunca chama a porta.
- O plano vale 15 minutos. O histórico da semana anterior vale 24 horas ou até a semana virar. Só a tela aberta e visível renova; **Atualizar** relê tudo.
- Os dados pertencem à conta que os leu: trocar de conta ou desconectar os apaga da memória e do `dashboard.json`. Uma falha mantém os últimos.
- Para incluir um conector, implemente `DashboardSourcePort`. Contagens, raias, prazos e ordem ficam em `DashboardSummary`, no `Domain`.

## Desempenho

Digitar atualiza só o editor. A resposta em andamento atualiza só a própria mensagem. Toda funcionalidade nova preserva isso.

- **Telas leem projeções, não a sessão.** No `body` e nas propriedades que ele usa, leia `sessions.projection(_:)`, `info(_:)`, `infos`, `selectedProjection` ou `sessionIDs`. `sessions.sessions`, `session(_:)` e `selectedSession` mudam a cada tecla e a cada trecho: use-os só em ações, ao executar, ou numa tela que mostra a sessão inteira e fica aberta por pouco tempo, como os detalhes da sessão. Passe a projeção ou o ID para a view filha, não uma `AgentSession` completa.
- **Resposta em andamento** chega à tela em blocos: desenhe `MessageNode.shown`. Copiar, ouvir e outras ações usam a mensagem inteira da sessão. O deslize ao acompanhar o fim é só do desenho (`DrawnGlide`); não anime a rolagem.
- **Dado novo da sessão numa tela** entra em `SessionProjection`, ou no nó da mensagem ou ação em `SessionTimeline`, e só é publicado quando o valor muda.
- **Mudança na sessão passa por `mutate`.** O padrão `.all` é seguro. Use `.info` ou `.stream` só quando a mudança couber na descrição de `SessionsController.Change`: classificar de menos deixa a tela desatualizada. Evento frequente do agente entra no lote de `PendingStream`, sem publicar a sessão a cada aviso.
- **Nada pesado no `body`.** Análise de texto, separação de diff, decodificação de imagem, leitura de disco e agregação ficam fora dele, e fora da thread principal quando crescem com o conteúdo. Reutilize `ContentAnalysis` (texto), `ThumbnailStore` (imagens), `FileSource` (arquivos), `loadedTurnFiles` (diff do turno) e `usageReport` (uso).
- **Realce de código** no `body` é só consulta (`SyntaxHighlighter.cached`). O cálculo usa `colored`, fora da thread principal. `HighlightBudgetTests` trava isso.
- **A busca de sessões** depende das projeções e de `searchRevision`, nunca do rascunho. `SessionSearchBudgetTests` trava isso.
- **Todo cache tem limite de bytes** e confere se o conteúdo ainda é o mesmo antes do uso. Resultado assíncrono só é aplicado se a sessão, o item e o pedido ainda forem os atuais.
- **Trabalho periódico só com a tela visível.** Saída em rajada é publicada em lotes. Durante um arraste, o valor fica local e só é salvo ao soltar.
- **Gravação do estado passa pelo `StateSaver`.** Não codifique JSON do estado na thread principal.
- **Rolagem da conversa** é decidida por `ScrollFollow`, com `ScrollPosition` presa ao fim. Não acrescente outro observador que role a conversa, e mantenha uma única view por linha da `LazyVStack`: já houve travamento por oscilação da altura estimada.

`RefreshBudgetTests` trava a regra principal: monta a tela, digita, recebe texto e falha se outra tela for refeita. Se ele falhar, corrija a leitura da tela em vez de aumentar o limite. Tela nova que fica visível junto da conversa recebe `BodyCounter.hit` no início do `body` e entra na lista do teste.

Ao mexer nesses caminhos, escreva um teste que conte operações (publicações, montagens, leituras ou consultas), não tempo, porque tempo varia com a máquina. Siga `SessionProjectionTests`, `UsageBatchingTests`, `TurnFilesTests`, `ContentAnalysisTests` e `ReadingPositionTests`. Uma otimização nova precisa de medição antes e depois, registrada no pull request. Sem ganho, ela sai.

## Estilo de código

- Siga as convenções do Swift usadas no projeto. Use quatro espaços de indentação, `UpperCamelCase` para tipos e `lowerCamelCase` para propriedades e métodos. Use inglês nos identificadores e português brasileiro nas mensagens da interface e nos comentários explicativos.
- Modele valores de domínio com `struct` e estados ou eventos com `enum`. Use identificadores tipados como `ConnectorID`, `SessionID` e `RunID`. Defina conformidades como `Sendable`, `Hashable` e `Codable` conforme o contrato do tipo.
- Mantenha estado observável de UI e dos controladores no `@MainActor` com `@Observable`. Nas views, siga o uso de `@Environment(AppModel.self)` para acessar o modelo compartilhado e `@State` para estado local. Encaminhe ações pelos controladores ou pelo `AppModel` e mantenha detalhes de transporte nos adaptadores.
- Prefira `let` para valores imutáveis, visibilidade restrita para implementação interna, `guard` para pré-condições e `switch` para estados. Use `async`/`await` nas portas assíncronas e injete dependências por protocolo para viabilizar testes determinísticos.
- Reutilize os componentes e tokens do design system. Preserve os rótulos de acessibilidade e os identificadores usados pelos testes e2e.

## Testes e verificação

- **Regra obrigatória:** todos os testes automatizados, incluindo testes unitários, de integração, de interface e de qualquer outra categoria, devem usar exclusivamente dados mocados ou sintéticos. É proibido usar dados reais ou acessar serviços, sistemas ou integrações reais. Simule todas as dependências externas com mocks, fakes ou outros dublês de teste.
- **Unitário é o padrão.** Tudo que puder ser verificado com teste unitário deve usar teste unitário. Escreva um e2e só quando o comportamento depender da tela montada, como posição de controles, foco, folha de confirmação ou ligação entre view e modelo. Explique no teste por que o unitário não basta.
- Lógica testável não fica na view. Leve regras puras para `Domain`, casos de uso para `Application` e coordenação de tela para `AppModel`, e teste lá.
- **Nenhum teste pode tomar o computador.** O usuário precisa continuar trabalhando durante a execução. É proibido ativar o app, mostrar janela na tela, mover o mouse, publicar eventos de mouse ou teclado no sistema e ler ou escrever na área de transferência geral. XCUITest não é permitido. `scripts/test.sh` recusa os casos conhecidos em `AppTests/` e `project.yml`.

### Pacote

- Use Swift Testing (`@Suite`, `@Test`, `#expect`). Teste regras puras em `DomainTests`, fluxos com fakes em `ApplicationTests` e a tradução do protocolo do provedor em `AdaptersTests`. Reutilize os dublês de transporte e as amostras em `AdaptersTests/Fixtures/`.

### App

- O alvo `MyWorkstationTests` usa Swift Testing e não tem app hospedeiro: ele compila os fontes de `App/`. Não o faça depender do alvo `MyWorkstation`, porque o XcodeGen definiria `TEST_HOST` e o Xcode abriria o app na tela.
- Nos unitários, crie o modelo com `TestModel.make(connecting:)`. Ele usa conectores simulados e uma pasta temporária própria.
- Nos e2e, use `HeadlessApp.run { app in … }`, que monta a `RootView` numa janela fora da tela e confere, ao final, que nada apareceu.
  - Interaja com `press`, `type`, `key` e `fill`. Eles usam ações de acessibilidade e eventos entregues direto à view.
  - Espere por condição com `wait` e `waitUntil`, sem atraso fixo. Para o fim de um turno, use `sessions.waitUntilIdle(_:)`.
  - Não abra menus nem popovers, que criam janelas próprias. Teste a ação por trás deles.
- Clique físico, abertura de menus e popovers, atalhos da barra de menus e animação de tela cheia ficam sem teste automatizado. Se uma mudança depender deles, diga ao usuário o que conferir à mão.

### Comandos

- `swift test` em `Packages/WorkstationCore/` verifica o pacote.
- Para um ciclo rápido só com os testes do app, rode `xcodegen generate` e depois `xcodebuild -scheme MyWorkstationTests -destination 'platform=macOS' -derivedDataPath build/DerivedData test`. Acrescente `-only-testing:MyWorkstationTests/<Suíte>` para rodar uma suíte.
- O `.xcodeproj` é gerado e ignorado pelo Git. Rode `scripts/install-hooks.sh` uma vez por clone: os hooks `post-merge`, `post-checkout` e `post-rewrite` executam `xcodegen generate` e evitam o erro "Cannot find 'X' in scope" após trazer arquivos novos. Se o Xcode ainda mostrar o erro, feche e reabra o projeto.
- `scripts/test.sh`, na raiz, roda a suíte completa: trava contra testes que tomam o computador, tokens, pacote, projeto Xcode e testes do app. O log dos testes do app fica em `build/test-app.log`.
- `scripts/build-release.sh` gera o app Release e `scripts/package-dmg.sh` o empacota em `build/dist/`. A versão vem de `CFBundleShortVersionString`, em `project.yml`, e a tag `v<versão>` aciona `.github/workflows/release.yml`.
