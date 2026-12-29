# Componentes

Este documento traduz o [protótipo](../my-workstation.html) em componentes nativos. Os parágrafos sobre a prévia descrevem o HTML existente. As regras de implementação formam o contrato proposto para o app. As medidas estão em pontos do macOS. Consulte [fundamentos](fundamentos.md), [tokens](tokens.json), [fluxos](fluxos.md), [SwiftUI](swiftui.md) e o [catálogo](catalogo.html).

## Regras comuns

- Use os tokens `space-1` a `space-10` conforme a escala. Os raios são `radius-control` 8, `radius-surface` 12 e `radius-composer` 18. Ícones usam `icon-small` 16 e `icon-default` 20. Alvos de ação no mínimo 32 × 32, normalmente 36 × 36. Texto pode crescer sem cortar ações essenciais.
- Usar cores semânticas de superfície, texto, borda, seleção, hover e foco do canvas escuro do protótipo. Não codificar cores por componente. Diferenciar estado também por texto, forma ou ícone. Anel de foco visível e contraste verificável contra a superfície adjacente.
- Estados comuns: normal, hover, pressionado, foco, desabilitado, carregando e erro quando aplicável. Desabilitado não dispara evento. Carregamento evita duplicidade. Ações só com ícone têm nome acessível, tooltip e alvo adequado. Todos os comandos devem funcionar por teclado e VoiceOver.

## Trilho de navegação

Na prévia, trilho vertical com ícones para Agentes, Entrada, Azure Boards, Teams, Azure Repos, Pipelines e GitHub. Seleção altera a área principal. Na implementação, largura fixa 52, ícones 20 em alvos 36, espaçamento 4 ou 8. Separadores e ações de conta organizados em grupos. Estado selecionado usa fundo e marcador, além de expor seleção acessível. Tab percorre comandos. Enter/Espaço ativa. Tooltip informa nome sem substituir rótulo acessível. Ao mudar de área, preservar navegação e anunciar o novo título. **Critério de aceite.** Cada destino é identificável sem visão, não há acionamento duplo e o foco continua previsível.

## Lista de sessões

Na prévia, painel com título, nova sessão e linhas com título, informação secundária e seleção. Na implementação, largura inicial 232, redimensionável entre 200 e 300. Divisor acessível por teclado, com valor anunciado e persistência local. Lista rola independentemente, linhas usam padding 8/12, intervalo 4 e altura suficiente para duas linhas. Texto longo trunca visualmente, preservando nome completo acessível. Selecionar carrega thread. Criar inicia fluxo de sessão. Exibir carregando, vazio e erro recuperável. **Critério de aceite.** Seleção permanece visível, não depende apenas de cor e redimensionar não oculta controles.

Numa sessão de projeto, um ponto `status-dot` com a cor do projeto fica à esquerda do nome. Ele é decorativo: o nome acessível do card já traz o projeto.

O card não tem botões próprios: as ações ficam no menu de contexto, com "Detalhes da sessão…" e "Ver no Git" no topo e "Excluir sessão" por último. As três também são ações de acessibilidade do card. "Ver no Git" fica desabilitado sem pasta de trabalho.

**Detalhes da sessão:** folha com largura `work-item-detail-width`, aberta pelo card e pelo cabeçalho da conversa. Mostra Git, itens citados, agente, atividade, uso e identificação. Linhas sem dado não aparecem. O número de arquivos modificados leva à pasta da sessão na tela do Git.

## Seletor de cor do projeto

Duas linhas de oito bolas, entre o nome e a pasta no formulário do projeto. O projeto novo abre com a primeira cor ainda sem uso. A escolhida tem anel e marca de confirmação. Cada bola é um botão com dica e nome acessível, como "Cor Azul", e anuncia a seleção. **Critério de aceite.** A escolha é reconhecível sem distinguir as cores e pode ser feita pelo teclado.

## Cabeçalho, thread e mensagem

Na prévia, cabeçalho contextual e conversa com mensagens e conteúdo associado. Na implementação, cabeçalho apresenta título, contexto e ações. Thread é região rolável, com ordem cronológica e mensagens identificadas por autor e horário quando disponíveis. A pergunta usa balão translúcido com `radius-bubble` e a resposta fica direto sobre o fundo. Em Reduzir Transparência, o balão usa `user-bubble`. Turno concluído fica em cinza; `accent` marca só o que está em andamento. Código preserva espaços e oferece cópia identificada. Nova mensagem mantém rolagem no fim apenas se usuário já estiver próximo do fim. Caso contrário oferece ação para ir ao fim. Anunciar respostas novas sem reler histórico. Estados: enviando, concluída, erro e tentativa novamente. Não perder texto em falha. **Critério de aceite.** VoiceOver lê autor e conteúdo em ordem e respostas longas continuam navegáveis.

## Menção Teams

A faixa de menção combina ícone de origem, nome do remetente e resumo. **Responder** abre a conversa original com foco no campo de resposta. Se a conversa estiver indisponível, mantenha a faixa com uma explicação e uma ação de recuperação quando houver.

A inserção de uma nova menção em uma resposta é uma evolução condicionada à integração. Quando disponível, `@` abre busca por pessoa, com identificador estável para que nomes iguais possam ser distinguidos. Setas percorrem sugestões, Enter insere e Esc fecha, mantendo o foco no campo. **Critério de aceite.** A pessoa consegue abrir e responder à menção existente por teclado e VoiceOver.

## Faixa de contexto

Na prévia, sessões contêm referências como issue, repositório e pipeline. Na implementação, chips de tipo e nome, ícone 16, altura mínima 32, espaçamento 8, com remoção nomeada quando editável. Mostrar overflow com contagem e lista acessível, sem descartar contexto. Seleção abre detalhes quando permitido. Remoção atualiza contexto antes do próximo envio. Estados de item indisponível e erro devem informar a causa. **Critério de aceite.** Contexto completo pode ser inspecionado e removido por teclado.

## Compositor e microfone

Na prévia, compositor possui seletor de modelo e microfone. Gravação altera visual do botão. Na implementação, superfície `radius-composer`, padding 12/16, campo multilinha com rótulo, ações de contexto, modelo, microfone e envio. Enviar apenas conteúdo válido. ⌘ + Enter envia e Enter insere quebra de linha. Informe o atalho e respeite a composição de caracteres com IME. Preservar rascunho em falha ou troca acidental.

Microfone é máquina de estados: **ocioso → solicitando permissão → gravando → processando → transcrição pronta**, com caminhos para negado, cancelado e erro. Ação de parar encerra captura. Cancelar descarta captura mediante indicação clara. Mostrar duração e indicador textual de gravação. Anunciar mudanças sem atualizações excessivas. Transcrição deve ser revisável antes de envio. Não enviar automaticamente. Permissão negada explica como resolver e mantém entrada textual disponível. **Critério de aceite.** Cada transição tem ação e feedback claros, inclusive perda de dispositivo e falha de transcrição.

## Seletor de agente e modelo

Na prévia, popover com busca, colunas de provedores/agentes, modelos e opções, favoritos e controles de raciocínio/velocidade. Layout se adapta ao espaço. Na implementação, gatilho mostra agente, modelo e resumo das opções; `expanded` acompanha popover. Busca filtra nomes e metadados, com vazio e limpar busca. Escolher agente filtra modelos. Escolher modelo atualiza seleção. Favorito é ação separada e nomeada, sem selecionar inadvertidamente. Raciocínio e velocidade exibem apenas opções suportadas pelo modelo. Valores selecionados ficam visíveis. Mudança de modelo preserva valores compatíveis e comunica qualquer ajuste necessário.

Abrir move foco para busca. Tab percorre controles, setas navegam opções, Enter seleciona, Escape fecha e devolve foco ao gatilho. Favoritos persistem por identificador estável. Modelo futuro fornece capacidades declarativas (opções e valores suportados, disponibilidade e limites), sem presumir que todos têm raciocínio ou velocidade. Estados indisponível, carregando e falha devem explicar e permitir recuperação. **Critério de aceite.** Mudança de agente/modelo, favorito, filtros e opções funcionam sem mouse. Seleção incompatível nunca é enviada silenciosamente.

## Botões e formulários

Na implementação, variantes primária, secundária, discreta, ícone e destrutiva compartilham altura 36, mínimo 32, raio 8 e padding horizontal 12. Ícone 16/20 e gap 8. Uma ação primária por contexto. A variante de interrupção (`error` sobre `error-surface`) ocupa o lugar da primária enquanto o agente trabalha. Campos têm rótulo persistente, descrição e erro associados. Placeholder não substitui rótulo. Validar no momento apropriado e indicar correção em texto. Estados de foco, inválido, somente leitura e desabilitado são distinguíveis. **Critério de aceite.** Ordem de tabulação segue ordem visual e mensagens de erro são anunciadas.

## Badges, vazios, diálogos e notificações

Na prévia, toast de status usa região ao vivo. Na implementação, badge combina texto e cor para status. Não deve parecer botão sem ação. Vazio explica situação e, quando útil, oferece ação direta. Erro oferece recuperação. Diálogo modal tem título, descrição, ação principal e cancelar, foco inicial apropriado, foco contido, Escape quando seguro e retorno ao invocador. Confirmação destrutiva identifica objeto e consequência. Toast informa resultado breve em região `polite`. Erro crítico recebe atenção apropriada e tempo suficiente, sem roubar foco. **Critério de aceite.** Usuário consegue identificar e recuperar falhas sem depender de cor ou tempo limitado.

## Controle de código-fonte

Barra lateral de `scm-sidebar-width`, ajustável entre `scm-sidebar-min-width` e `scm-sidebar-max-width`, área de trabalho com abas e barra de status de `scm-status-bar-height`.

- **Linha de arquivo:** altura `scm-row-height`, selo da linguagem, nome, pasta, totais e letra do estado. A cor nunca é o único sinal: a letra e o nome acessível dizem o mesmo. Excluído aparece riscado. As ações surgem ao passar o mouse e também ficam no menu de contexto.
- **Diff:** fundos derivados de `success` e `error` com opacidade, com sinal de mais ou menos em linha. O bloco atual tem uma barra à esquerda. Abaixo de 560 pt, só em linha.
- **Conflito:** adição em `success`, mudança em `info` e conflito em `error`, com legenda. Cada trecho traz as ações na própria faixa. Abaixo de 560 pt, uma versão por vez.
- **Grafo:** a cor segue a coluna. Merge é um círculo vazado e o HEAD tem um halo. Etiquetas: HEAD em `accent`, branch em `info`, remota neutra e tag em `warning`, com ícone próprio.

## Área do Azure DevOps

Boards, Repos e Pipelines usam a mesma composição, centralizada e com até `work-list-max-width`: origem com selo, título, subtítulo, filtros com rótulo persistente, contagem e cartões.

- **Cartão:** altura mínima `work-item-min-height`, raio `radius-card`, título, metadados e estado. Abaixo de 520 pt, o estado desce para baixo dos metadados.
- **Estado:** nome original do processo do Azure. O tom segue a categoria: proposto neutro, em andamento e resolvido em `approval`, concluído em `success`.
- **Detalhes do item:** folha de `work-item-detail-width` com descrição, estado, responsável, projeto e iteração. **Salvar** só fica ativo quando o estado muda e leva à confirmação da operação.

## Dashboard

Largura de até `dashboard-max-width`, sem painel de sessões. Abaixo de `layout-compact-below`, os painéis das semanas ficam um sobre o outro.

- **Origem:** GitHub em `accent` e Azure DevOps em `approval`, no gráfico e no ícone do card. O nome da origem sempre acompanha a cor.
- **Card:** origem com tipo e número, título, projeto e selos. Atrasado em `error`, prazo de hoje em `warning`, revisão e PR aberto em `approval`.
- **Sem dados:** "–" quando a parte ainda não foi lida; zero só quando a leitura não encontrou nada.

## Reuso por integração

Na implementação, Boards reutiliza lista, filtros, badge de estado e detalhes de item. Repos e GitHub reutilizam navegador de repositórios, listas e detalhes de PR com autor, status e ações disponíveis. Pipelines reutiliza lista de execuções, badge e painel de logs acessível. Teams reutiliza lista de conversas, thread e menção. Inbox reutiliza lista de itens, não lido e ações de triagem. Carregamento, vazio, erro, permissão e dados desatualizados usam os mesmos padrões. Cada integração mantém seus nomes e ações próprios. Componentes não presumem equivalência de recursos entre provedores. **Critério de aceite.** Navegação, seleção e estados têm comportamento consistente, com conteúdo e permissões específicos da integração.
