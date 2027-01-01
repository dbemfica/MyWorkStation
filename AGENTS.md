# Instruções do projeto

As [regras de segurança](#segurança-e-dados-sensíveis) são obrigatórias para todos os agentes, colaboradores e automações, em toda tarefa e em qualquer branch. Aplique-as desde a coleta de dados até a publicação, inclusive em trabalho delegado, alterações locais, exemplos e arquivos gerados. Se houver suspeita de exposição ou uma verificação obrigatória falhar ou estiver indisponível, **bloqueie o commit, o envio e a publicação afetados** até resolver a causa e repetir as verificações.

## Worktrees

- Crie uma worktree Git com uma branch própria para cada nova demanda, antes de editar qualquer arquivo. Todas as worktrees devem ficar dentro da pasta `.worktrees/` na raiz do projeto (ex.: `.worktrees/<nome-da-demanda>`). Faça as alterações e execute as verificações nessa worktree.

## Desenvolvimento orientado por testes (TDD)

- Para toda implementação ou correção, comece escrevendo um teste automatizado que descreva o comportamento esperado. Execute-o e confirme que ele falha pelo motivo esperado antes de alterar o código de produção.
- Faça a menor alteração necessária para o teste passar. Depois, refatore conforme necessário e execute os testes relevantes novamente.
- Preserve os testes existentes. Antes de editar, remover, desabilitar ou substituir qualquer teste existente, apresente a justificativa e aguarde autorização explícita do usuário.

## Encerramento da demanda

- Antes de concluir, confira o conteúdo que será entregue e informe quais verificações de segurança executou, os resultados e eventuais pendências. Omita valores sensíveis e caminhos pessoais do relatório.
- Ao concluir as alterações e as verificações, resuma o resultado e pergunte ao usuário se prefere abrir um pull request (PR) ou fazer o merge na branch `main` local.
- Aguarde a escolha explícita do usuário antes de abrir o PR ou fazer o merge.

## Segurança e dados sensíveis

O repositório é público. Trate qualquer conteúdo enviado como permanentemente exposto. Isso inclui o histórico, nomes de arquivos e branches, commits, tags, issues, PRs, comentários, notas de versão, logs e artefatos do GitHub Actions.

### O que nunca entra no repositório

- Segredos reais, inclusive chaves privadas, tokens, PATs, senhas, cookies, URLs assinadas, strings de conexão e cabeçalhos de autenticação. A proibição inclui valores parciais ou codificados, como credenciais em Base64.
- Arquivos de ambiente e autenticação, certificados, perfis de assinatura e configurações locais. Modelos como `.env.example` só podem conter nomes de variáveis e valores vazios ou claramente fictícios.
- Dados pessoais ou internos, como e-mails privados, identificadores de contas, nomes de clientes, organizações e projetos privados, hosts, IPs internos e caminhos pessoais.
- Estado do app (`state.json`, backups, `dashboard.json`, conversas e anexos), logs, caches, `build/` e capturas com dados reais. Confira também o conteúdo visível e os metadados de imagens, binários e documentos.

### Coleta e uso de dados

- Use só os dados necessários à tarefa. Para verificar uma configuração, consulte a presença ou o estado da credencial. Nunca peça segredos na conversa. Não despeje o ambiente nem extraia valores do Keychain para diagnóstico.
- Mantenha dados privados fora de prompts, ferramentas externas, telemetria e relatórios de falha. Nas funcionalidades do app, envie apenas os dados necessários à ação solicitada, ao destino autorizado. Não anexe automaticamente arquivos locais, conversas ou diagnósticos.
- Crie testes, exemplos e `Fixtures/` do zero com dados sintéticos, como `pessoa@exemplo.test` e `https://dev.azure.com/exemplo`. É proibido reutilizar respostas reais, mesmo editadas. Em testes de detecção, gere o padrão fictício em memória e impeça que a saída de falha revele o valor.

### Credenciais no código

- Toda credencial gerenciada pelo app deve, se persistida, ficar exclusivamente no Keychain do macOS. A regra cobre PATs (incluindo o do Azure DevOps), tokens de acesso e de renovação, chaves de API, senhas e outros segredos, sejam fornecidos pela pessoa ou obtidos pelo app. Use o `SecretStore` com `KeychainSecretStore` em produção e vincule a credencial à conta e ao destino. O PAT do Azure DevOps usa a URL da organização como conta.
- Quando o SDK gerencia a autenticação, o cache persistente do SDK também deve ficar exclusivamente no Keychain, em um grupo privado do app, como no MSAL. Se a escrita no Keychain falhar ou estiver indisponível, sinalize a falha de persistência e não grave a credencial em outro lugar.
- Na autenticação delegada a uma CLI, preserve o login compartilhado. A CLI administra as próprias credenciais e o app não deve copiá-las nem persistir uma cópia. Se o mesmo conector também gerencia uma credencial própria, aplique a regra do Keychain a ela.
- Credencial nunca vai para preferências, estado salvo, arquivos ou bancos de dados locais, caches em disco fora do Keychain, logs, mensagens de erro, URLs ou argumentos de processo. Ao trocar de conta ou destino ou ao desconectar, descarte a cópia em memória. Na tela, use `SecretField`, que não mostra o valor salvo.
- Nas requisições autenticadas do app, valide o destino permitido pelo conector antes de anexar a credencial, inclusive em URLs de paginação. Use HTTPS, o cabeçalho `Authorization` e `URLSessionHTTPClient.isolated()`, sem redirecionamentos, cookies ou cache em disco.
- Filtre o ambiente final dos processos filhos com `EnvironmentSanitizer`, inclusive variáveis extras. Passe erros e diagnósticos externos pelo `DiagnosticRedactor` antes de exibir, salvar ou encaminhar. Registre apenas os campos de diagnóstico necessários e seguros.
- Para cada novo formato de credencial, teste separadamente a ocultação no `DiagnosticRedactor`, a detecção pelo Gitleaks e a inspeção do pacote por `scripts/check-release.py`. Acrescente as regras que faltarem em cada proteção, inclusive em `.gitleaks.toml` quando necessário. Cubra novas variáveis sensíveis no `EnvironmentSanitizer`.
- Toda integração que guarda ou envia credencial precisa de testes com dados sintéticos. Verifique o armazenamento usado em produção, a ausência de gravação alternativa e que a credencial não aparece nas preferências, no estado salvo, em erros nem em outro destino. Use dublês para o armazenamento de segredos e para os provedores. Siga `CredentialPersistenceTests`, `ConnectorSecretTests`, `AzureDevOpsSecretTests`, `PublicationPrivacyTests` e `scripts/test-credential-storage.py`.

### Antes de cada commit

1. Confira `git status --short` e inclua apenas os arquivos e trechos da tarefa. Adicione novos arquivos privados e saídas locais ao `.gitignore` antes de gerá-los. Confira se `git ls-files -ci --exclude-from=.gitignore` retorna vazio.
2. Verifique localmente as identidades de autor e de quem cria o commit. Use o e-mail `noreply` do GitHub ou um endereço que o titular autorizou para divulgação pública. Aplique a mesma regra ao criar tags anotadas.
3. Confirme que `git config core.hooksPath` aponta para `scripts/hooks` e que o hook é executável. Se necessário, rode `scripts/install-hooks.sh`. Execute `scripts/hooks/pre-commit` sobre o índice final. Ele verifica arquivos protegidos e roda o Gitleaks com os valores ocultos.
4. Revise localmente `git diff --cached`, a mensagem e os arquivos binários. Procure também dados pessoais e internos que os detectores podem deixar passar. Se o índice mudar, repita as verificações.

### Antes de enviar commits, tags ou abrir um PR

- Confira o destino, as referências e **cada commit a enviar**, inclusive mensagens, autores, arquivos removidos depois e metadados de tags. Revise o histórico localmente, por exemplo com `git log --format=fuller -p origin/main..HEAD` quando a base for `origin/main`. No primeiro envio, revise todo o histórico que será publicado.
- Execute `gitleaks git --redact --config .gitleaks.toml --log-opts="--all"` antes do envio. A verificação do GitHub Actions ocorre depois que o conteúdo chega ao GitHub. Revise também o texto e os anexos de issues, PRs e releases antes de publicá-los.

### Preservação das proteções

- Não use `--no-verify`, desative hooks ou force a inclusão de arquivos ignorados no projeto. Não enfraqueça `.gitignore`, `.gitleaks.toml`, `scripts/check-release.py`, testes, hooks ou workflows de segurança e distribuição para liberar uma alteração.
- Uma exceção de detecção exige autorização explícita do usuário e deve se limitar a um valor sintético específico em um único arquivo. Nunca ignore uma pasta, uma categoria de segredos ou um alerta sem investigar.
- Ao alterar as proteções, rode `python3 scripts/test-publication.py`, `python3 scripts/test-protected-files.py` e `python3 scripts/test-repository.py`. Para mudanças na distribuição, rode também `python3 scripts/test-package-dmg.py` e, depois de compilar, `python3 scripts/test-appcast.py`. Siga o TDD para cobrir novos riscos.

### Distribuição e GitHub Actions

- Gere a versão do commit revisado com `scripts/release.sh`, que compila a tag neste Mac com `scripts/build-release.sh` e `scripts/package-dmg.sh`. O GitHub Actions é a alternativa manual, com `--actions`. Exija a verificação da assinatura e a inspeção por `scripts/check-release.py` no app e no DMG montado. Gere o `appcast.xml` com `scripts/generate-appcast.sh`, que confere as assinaturas com a chave pública do app. Confira que os anexos da release contêm somente o DMG gerado, seu arquivo SHA-256 e o `appcast.xml` assinado.
- A chave privada das atualizações fica só no Keychain do responsável e no segredo `SPARKLE_PRIVATE_KEY`. Passe-a apenas pela entrada padrão, nunca por argumento, arquivo ou log.
- Use permissões mínimas e fixe as actions pelo SHA completo. Reserve os segredos do GitHub Actions à etapa que precisa deles. Nunca imprima seus valores, habilite rastreamento de comandos com segredos ou inclua material de assinatura em caches, logs ou artefatos. Remova os arquivos temporários mesmo em caso de falha.
- Mantenha código de PRs não confiáveis isolado de segredos e permissões de escrita. Preserve a separação entre a compilação e o job que publica a release.

### Se houver suspeita de exposição

1. Interrompa o envio e avise o usuário em privado. Informe o tipo de dado, o local afetado e se houve publicação, sem reproduzir o valor.
2. Se uma credencial foi exposta, peça a revogação e a substituição no provedor **antes** da limpeza. Verifique também logs, artefatos, comentários e releases afetados. Apagar o arquivo não desfaz a exposição.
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
- A sessão que terminou o turno e deixou uma tarefa em segundo plano (`isAwaitingBackground`) também fica em "Trabalhando", com o compositor livre. O `status` continua `completed`, e o aviso "Concluída" sai uma vez, quando tudo termina.
- A sessão só sobe quando aguarda ação do usuário, como uma aprovação, ou quando termina, falha ou é pausada. Soltas e de projeto dividem a mesma lista, sem agrupamento.
- A regra fica em `SessionOrganizer`, no `Domain`. Não a duplique nas views.

## Conectores

- Um conector integra um agente ou serviço externo. O protocolo `WorkstationConnector`, definido em `Sources/Application/Connector.swift` no pacote, cobre pré-requisitos, estado, conexão, reconexão, desconexão e disponibilidade de capacidades.
- `ConnectorDescriptor` declara identidade estável, tipo (`agent` ou `service`), capacidades e contribuições opcionais ao trilho. `CapabilityStatus` expressa o resultado em execução (`available`, `absent` ou `failed`). Preserve essa distinção ao tratar falhas.
- Implemente apenas as portas que a integração oferece. `Ports.swift` define `AgentRuntimePort`, que transmite eventos normalizados do turno. `WorkPorts.swift` contém portas para itens de trabalho, repositórios, pull requests, automações e Entrada. `MessagingPorts.swift` define a porta de mensagens. `ConnectorConfigurable` expõe campos de configuração local sem segredos. Uma credencial informada pela pessoa usa um campo `secret` e `ConnectorSecretsConfigurable`, que a grava no `SecretStore` (Keychain; `InMemorySecretStore` nos testes), nunca nas preferências.
- Coloque a implementação na pasta do provedor em `Sources/Adapters/`, mantenha o descritor oficial em `Sources/Adapters/Connectors/Descriptors.swift` e registre a instância em `App/Composition/AppComposition.swift`. O `ConnectorRegistry` valida os IDs e os metadados das contribuições. Reutilize os transportes e executores de `Sources/Adapters/Process/` quando aplicável.
- `ConnectorsController` coordena a conexão e as capacidades por conector. `RailComposer` monta o trilho com Dashboard, Agentes, Entrada e Configurações entre os destinos nativos e inclui contribuições de conectores habilitados com conexão estabelecida, respeitando capacidades ausentes. Para uma contribuição com tela própria, associe seu ID à view em `App/Features/Contributed/ContributedViews.swift`.
- Nos adaptadores, converta respostas e falhas do provedor para os tipos do projeto. Use o fluxo oficial de autenticação e siga as [regras de armazenamento de credenciais](#credenciais-no-código). Desconectar no app encerra a integração local e preserva o login compartilhado da ferramenta.

## Contas dos agentes

- Comportamento, isolamento de cada CLI e limites em [docs/contas-de-agentes.md](docs/contas-de-agentes.md). Atualize o documento quando eles mudarem.
- Identifique a conta por `AgentAccountRef` (agente e conta), nunca só por `ConnectorID`. `AgentAccountsController` resolve o conector, o estado e o bloqueio de cada uma.
- A conversa só muda de conta quando o usuário escolhe outra, e a troca leva o histórico como na troca de agente. Sem conexão, o envio é bloqueado: nunca recorra a outra conta.
- Todo processo de uma conta adicional recebe o ambiente de `AgentProfile`. O perfil padrão da CLI não é alterado.
- A pasta e a identidade da conta não vão para logs nem para erros salvos.
- Cota e tokens são por conta em `AccountUsage`, só em memória. O consumo é filtrado pelos registros (`UsageRecord`), não pela conta atual da conversa. Percentuais de cota nunca são somados.

## Troca de agente

- Comportamento, limites e diferenças por conector em [docs/troca-de-agente.md](docs/troca-de-agente.md). Atualize o documento quando eles mudarem.
- Cada `AgentAccountRef` tem o próprio `ProviderSessionBinding`, com o ponto até onde a sessão nativa conhece a conversa. `providerSessionRef` é só o vínculo da conta selecionada.
- O que vai ao agente é decidido por `HandoffPlanner`, no `Domain`. Não monte histórico em views nem em adaptadores.
- Todo envio com histórico é gravado antes de sair e confirmado depois. Entrega incerta nunca é repetida sozinha.
- O conector emite `resumeRefused` só com uma resposta explícita do agente. Tempo esgotado, queda e erro de transporte não contam.
- Mudou a troca ou um conector de agente? `AgentMatrixTests` precisa continuar cobrindo as 20 direções.

## Comandos personalizados

- Comportamento e limites em [docs/comandos-personalizados.md](docs/comandos-personalizados.md). Atualize o documento quando eles mudarem.
- Nome, ciclo, limite e expansão ficam em `CustomCommandRules`, no `Domain`. Não os repita em views nem em adaptadores.
- A sequência é uma cópia resolvida no envio (`CommandSequence`): editar o cadastro não muda o que já começou ou está na fila.
- Só um fim bem-sucedido libera a próxima etapa. Nenhuma etapa é reenviada sozinha nem troca de agente ou de conta.
- Prompts e argumentos ficam fora de logs, erros e resumos de sessão.

## Dashboard

- `DashboardController` guarda uma cópia por conector e decide quando consultar o serviço. A tela lê só `summary` e nunca chama a porta.
- O plano vale 15 minutos. O histórico da semana anterior vale 24 horas ou até a semana virar. Só a tela aberta e visível renova; **Atualizar** relê tudo.
- Os dados pertencem à conta que os leu: trocar de conta ou desconectar os apaga da memória e do `dashboard.json`. Uma falha mantém os últimos.
- Para incluir um conector, implemente `DashboardSourcePort`. Contagens, raias, prazos e ordem ficam em `DashboardSummary`, no `Domain`.

## Refinamento de requisitos

- Comportamento e limites em [docs/refinamento-de-requisitos.md](docs/refinamento-de-requisitos.md). Atualize o documento quando eles mudarem.
- As fases e as transições ficam em `RequirementRefinement`, no `Domain`. Enquanto `isRefining`, todo turno sai em planejamento e com `refusesEdits`. A sessão só deixa o planejamento por aprovação ou cancelamento.
- O texto do card é dado de terceiros: vai ao agente delimitado por `RefinementInstructions` e nunca é registrado em log.
- Todo texto gravado no card passa por `CardBlock`. Um bloco danificado bloqueia a gravação.
- Para incluir um serviço, implemente `RefinementCardPort` e, para gravar, `RefinementCardWritingPort`.

## Desempenho

Digitar atualiza só o editor. A resposta em andamento atualiza só a própria mensagem. Toda funcionalidade nova preserva isso.

- **Telas leem projeções, não a sessão.** No `body` e nas propriedades que ele usa, leia `sessions.projection(_:)`, `info(_:)`, `infos`, `selectedProjection` ou `sessionIDs`. `sessions.sessions`, `session(_:)` e `selectedSession` mudam a cada tecla e a cada trecho: use-os só em ações, ao executar, ou numa tela que mostra a sessão inteira e fica aberta por pouco tempo, como os detalhes da sessão. Passe a projeção ou o ID para a view filha, não uma `AgentSession` completa.
- **Resposta em andamento** chega à tela em blocos: desenhe `MessageNode.shown`. Copiar, ouvir e outras ações usam a mensagem inteira da sessão. O deslize ao acompanhar o fim é só do desenho (`DrawnGlide`); não anime a rolagem.
- **Resposta longa** só monta o que está perto da janela. `RestingChunk` troca cada trecho distante por um espaço da altura medida. Ficam montados os trechos com imagem, com o foco da seleção ou com o VoiceOver ligado. Bloco novo que muda de altura sozinho depois de desenhado precisa entrar em `MarkdownChunk.canRest`. A análise continua de onde parou, com `MarkdownDocument`. `LongAnswerCostTests` trava isso.
- **Dado novo da sessão numa tela** entra em `SessionProjection`, ou no nó da mensagem ou ação em `SessionTimeline`, e só é publicado quando o valor muda.
- **Mudança na sessão passa por `mutate`.** O padrão `.all` é seguro. Use `.info` ou `.stream` só quando a mudança couber na descrição de `SessionsController.Change`: classificar de menos deixa a tela desatualizada. Evento frequente do agente entra no lote de `PendingStream`, sem publicar a sessão a cada aviso.
- **Surgimento de itens** usa `.entrance` (`Entrance.swift`): só opacidade e deslocamento do desenho, uma vez por chave de `EntranceMemory`. Não anime altura nem largura. Lista que abre com mais de `EntranceTiming.limit` linhas aparece direto. `EntranceBudgetTests` confere que a animação não refaz telas.
- **Nada pesado no `body`.** Análise de texto, separação de diff, decodificação de imagem, leitura de disco e agregação ficam fora dele, e fora da thread principal quando crescem com o conteúdo. Reutilize `ContentAnalysis` (texto), `ThumbnailStore` (imagens), `FileSource` (arquivos), `loadedTurnFiles` (diff do turno) e `usageReport` (uso).
- **Realce de código** no `body` é só consulta (`SyntaxHighlighter.cached`). O cálculo usa `colored`, fora da thread principal. `HighlightBudgetTests` trava isso.
- **A busca de sessões** depende das projeções e de `searchRevision`, nunca do rascunho. `SessionSearchBudgetTests` trava isso.
- **Todo cache tem limite de bytes** e confere se o conteúdo ainda é o mesmo antes do uso. Resultado assíncrono só é aplicado se a sessão, o item e o pedido ainda forem os atuais.
- **O ritmo segue a janela.** Cada janela está em foco, visível, encoberta ou oculta (`WindowActivity`). Os intervalos ficam só em `RefreshPace`, no `Domain`: não escreva outro numa view nem num controlador. Os dados seguem a janela mais ativa; o texto da resposta, a janela mais ativa que mostra a conversa; relógios e efeitos, a própria janela. Comportamento e limites em [docs/ritmo-da-interface.md](docs/ritmo-da-interface.md). Atualize o documento quando eles mudarem.
- **Peças do ritmo.** Lote usa `PacedBatch`. Consulta que se repete usa `PeriodicRound`, ligada à tela por `.modifier(UsesRound(round:))`. Relógio na tela usa `PacedTimeline`, e indicador de atividade, `ActivitySpinner`. Símbolo que pulsa usa `PulsingSymbol`: animação sem fim do SwiftUI, como `symbolEffect`, refaz o layout da janela a cada quadro. `SessionBadgeMotionTests` trava isso. Animação que surge sozinha confere `windowPresentation.moves`. Nenhum evento é descartado nem atrasado por causa da janela.
- **Ação que usa o conteúdo de uma resposta em andamento** lê `sessions.currentSession(_:)`, que inclui o que ainda não chegou à tela.
- **Trabalho periódico só com a tela visível.** Saída em rajada é publicada em lotes. Durante um arraste, o valor fica local e só é salvo ao soltar.
- **Gravação do estado passa pelo `StateSaver`.** Não codifique JSON do estado na thread principal.
- **Menu dentro de lista preguiçosa** (`LazyVStack`) usa `.menuStyle(.button).buttonStyle(.plain)`. Com `.borderlessButton`, o layout pode se refazer sem parar e travar o app.
- **Rolagem da conversa** é decidida por `ScrollFollow`, com `ScrollPosition` presa ao fim. Não acrescente outro observador que role a conversa, e mantenha uma única view por linha da `LazyVStack`: já houve travamento por oscilação da altura estimada. O trecho final, escolhido por `ThreadTail`, é a última linha dela, e o marcador do fim fica fora: com outra linha abaixo, a pilha descartava a que fosse mais alta que a janela. `LongAnswerScrollTests` trava isso.

`RefreshBudgetTests` trava a regra principal: monta a tela, digita, recebe texto e falha se outra tela for refeita. Se ele falhar, corrija a leitura da tela em vez de aumentar o limite. Tela nova que fica visível junto da conversa recebe `BodyCounter.hit` no início do `body` e entra na lista do teste.

Ao mexer nesses caminhos, escreva um teste que conte operações (publicações, montagens, leituras ou consultas), não tempo, porque tempo varia com a máquina. Siga `SessionProjectionTests`, `UsageBatchingTests`, `TurnFilesTests`, `ContentAnalysisTests` e `ReadingPositionTests`. Uma otimização nova precisa de medição antes e depois, registrada no pull request. Sem ganho, ela sai.

## Idioma da interface

- Comportamento, camadas e cuidados em [docs/idioma-da-interface.md](docs/idioma-da-interface.md). Atualize o documento quando eles mudarem.
- Todo texto novo da interface entra em `App/Resources/Localizable.xcstrings`, em português e em inglês. Na tela, use `UIText`; no pacote, `AppText`. `scripts/check-translations.py` confere.
- O que vai aos agentes, aos cards e aos serviços continua em português e não depende do idioma escolhido.
- Use `interfaceSheet` e `interfacePopover` no lugar de `.sheet` e `.popover`.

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
- `scripts/build-release.sh` gera o app Release e `scripts/package-dmg.sh` o empacota em `build/dist/`. A versão vem de `CFBundleShortVersionString`, em `project.yml`. `scripts/release.sh` cria a tag `v<versão>`, gera os arquivos e publica. A tag não aciona o `.github/workflows/release.yml`, que só roda à mão ou com `scripts/release.sh --actions`. Ao mudar esse processo, rode `python3 scripts/test-release.py`.
