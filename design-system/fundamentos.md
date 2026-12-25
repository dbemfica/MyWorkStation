# Fundamentos

Os valores em [tokens.json](tokens.json) são a fonte única do design system. Os tamanhos representam pontos no macOS e são emitidos em pixels CSS para o catálogo. Avalie a fidelidade pelas proporções e hierarquia do [mockup](../mockups/04-sidebar-compacta.png).

## Estrutura da janela

```text
┌────────┬─────────────────────┬──────────────────────────────────┐
│ Trilho │ Painel de sessões   │ Workspace                        │
│ ícones │ Cabeçalho e ações   │ Cabeçalho contextual             │
│ 52 pt  │ Sessões em execução │ Histórico ou conteúdo rolável    │
│        │ Rolagem independente│ Contexto e compositor            │
└────────┴─────────────────────┴──────────────────────────────────┘
```

| Região | Regra no macOS | Tokens |
|---|---|---|
| Janela | 1240 × 840 pt inicial e 720 × 520 pt mínima, sujeitos ao espaço disponível. Restaure as dimensões escolhidas pelo usuário. Use controles nativos de janela. | `window-default-*`, `window-min-*` |
| Trilho | 52 pt fixos e alvos de 36 × 36 pt. Alinhe os ícones no centro. Configurações podem ficar no rodapé. | `rail-width`, `rail-target` |
| Painel lateral | 232 pt iniciais e intervalo de 200 a 300 pt, condicionado ao espaço do workspace. Permita redimensionar e recolher por ação explícita. O botão para reabrir fica disponível no trilho. | `session-sidebar-*`, `workspace-min-width` |
| Workspace | Área flexível, com pelo menos 400 pt de largura antes do padding. Alinhe cabeçalho, contexto e editor do chat. Histórico e listas rolam em suas regiões. | `workspace-min-width`, `workspace-padding-*` |
| Compositor | Fica abaixo do histórico com o campo à vista. A altura interna do editor cresce entre 64 e 192 pt antes de rolar. | `conversation-max-width`, `composer-text-*-height` |
| Seletor de modelo | Popover ancorado ao botão. Largura preferida de 624 pt e altura máxima de 440 pt, limitadas pelo espaço da janela. As listas rolam dentro do seletor. | `picker-width`, `picker-max-height` |

| Largura da janela | Adaptação |
|---|---|
| A partir de 1040 pt | Trilho e painel expandidos por padrão. Padding de 32 pt. Mostre as três colunas do seletor e metadados auxiliares quando couberem. |
| De 900 a 1039 pt | Padding de 24 pt. Comprima o painel dentro do intervalo e mantenha os rótulos de ação da sessão. O contexto pode quebrar em duas linhas. |
| De 720 a 899 pt | Padding de 16 pt. Painel próximo do mínimo. Se o seletor perder espaço, mova os provedores para a primeira linha e mantenha modelos e opções acessíveis. Ofereça recolhimento explícito do painel. |

Em ampliação de texto, quebre linhas antes de cortar ações. Permita rolagem em listas e diálogos. O elemento selecionado deve continuar visível ao recuperar foco. Na conversa, mantenha a posição de quem está lendo mensagens anteriores. Mostre **Ir para o fim** quando surgirem mensagens abaixo da área visível.

## Cor

| Papel | Tokens | Uso |
|---|---|---|
| Superfícies e camadas | `canvas`, `rail`, `sidebar`, `surface`, `overlay` | Área de trabalho, trilho, painel, cartões e interfaces flutuantes. |
| Hierarquia de leitura | `text-emphasis`, `text`, `text-secondary`, `text-tertiary` | Título e negrito, resposta, metadados e horário. Use `text-tertiary` só sobre `canvas`. |
| Divisões e controles | `separator`, `border`, `hover` | Divisão decorativa, contorno funcional e resposta ao ponteiro. |
| Ação principal e foco | `accent`, `accent-hover`, `on-accent`, `focus` | Ações primárias, texto sobre destaque e anel de foco. |
| Seleção | `selection` | Fundo do item selecionado. Acompanhe com ícone ou marcador e estado acessível. |
| Estado | `success`, `warning`, `error` e suas superfícies | Resultado, espera, falha e recuperação. Use rótulo ou ícone além da cor. |
| Atividade da sessão | `info`, `input` | `info` marca execução e retomada; `input` marca perguntas ao usuário. Sempre com rótulo e ícone no status do card. |
| Voz | `recording`, `on-recording` | Captura ativa com rótulo **Ouvindo…**. Diferencie gravação e erro pelo ícone e pelo texto. |
| Conversa | `user-bubble`, `link`, `code-*`, `syntax-*` | Pergunta sem transparência, links, código e realce de sintaxe. |
| Aprovação e pausa | `approval`, `approval-surface`, `paused` | Pedido de aprovação na conversa e sessão pausada. |
| Origem | `source-teams` | Apoio à identificação de Teams. O nome da integração continua disponível em texto. |
| Tipo de item | `work-item-*` | Ponto decorativo ao lado do nome do tipo, na área do Azure DevOps. Nunca é o único sinal nem cor de texto. Tipo desconhecido usa `text-secondary`. |
| Projeto | `project-*` | As 16 cores que a pessoa pode dar a um projeto. Ponto à esquerda do nome do projeto e bolas do seletor. Nunca é o único sinal nem cor de texto, e não indica estado. |

Pares de cores de referência em sRGB, medidos pelo gerador. Use **4,5:1** como piso para o texto padrão e **3:1** para contornos e ícones necessários à operação. Os valores da tabela são arredondados para leitura. O gerador compara o valor sem arredondamento. [WCAG 2.2, contraste de texto](https://www.w3.org/WAI/WCAG22/Understanding/contrast-minimum.html) · [Contraste de elementos](https://www.w3.org/WAI/WCAG22/Understanding/non-text-contrast.html)

| Primeiro plano / fundo | Contraste |
|---|---:|
| `text` / `canvas` | 14,04:1 |
| `text-secondary` / `surface` | 5,81:1 |
| `text-secondary` / `selection` | 4,73:1 |
| `on-accent` / `accent` | 10,99:1 |
| `on-recording` / `recording` | 6,93:1 |
| `focus` / `selection` | 8,85:1 |
| `border` / `surface` | 3,27:1 |
| `success` / `success-surface` | 9,35:1 |
| `warning` / `warning-surface` | 7,48:1 |
| `error` / `error-surface` | 5,64:1 |
| `text-tertiary` / `canvas` | 5,16:1 |
| `link` / `canvas` | 7,85:1 |
| `code-text` / `code-background` | 12,48:1 |
| `approval` / `approval-surface` | 6,91:1 |

Use `separator` e `component-border` para elementos decorativos. Quando um contorno for necessário sobre `selection`, use um marcador com contraste suficiente, como `focus`. O par `border` / `selection` fica abaixo de 3:1.

## Tipografia e iconografia

Use a fonte do sistema pelo framework. Use a variante monoespaçada do sistema em hashes, código e logs. Os valores representam tamanho e altura de linha de referência. Deixe o texto crescer quando a pessoa aumentar o tamanho de leitura. [Apple HIG, tipografia](https://developer.apple.com/design/human-interface-guidelines/typography)

| Papel | Tamanho / linha | Peso | Aplicação |
|---|---|---|---|
| `window-title` | 32 / 38 | Negrito | Título da tarefa ou da área |
| `section-title` | 20 / 26 | Seminegrito | Seções e agrupamentos |
| `composer` | 16 / 22 | Regular | Texto em edição no compositor |
| `body` | 14 / 20 | Regular | Mensagens, descrição e conteúdo |
| `body-emphasis` | 14 / 20 | Seminegrito | Título de sessão e ações com destaque |
| `label` | 13 / 18 | Seminegrito | Botões, filtros e campos |
| `metadata` | 12 / 16 | Regular | Projeto, modelo, horário ou origem |
| `caption` | 11 / 15 | Regular | Ajuda breve e informações secundárias |
| `conversation-title` | 18 / 24 | Seminegrito | Título da conversa, em uma linha |
| `session-info` | 12 / 18 | Regular | Projeto, provedor, modelo e estado |
| `question`, `answer` | 15 / 24, 15 / 25 | Regular | Pergunta e resposta |
| `activity` | 14 / 21 | Regular | Ações do turno |
| `code-block` | 13 / 21 | Regular | Blocos de código e comandos |
| `markdown-h1`, `-h2`, `-h3` | 22 / 30, 19 / 27, 16 / 24 | Seminegrito | Títulos da resposta |

Os papéis da conversa têm `exact: true`: a altura de linha é o total renderizado e cresce com as preferências de fonte. Não some espaçamento a ela.

Use ícones SF Symbols monocromáticos com 16 pt em controles e 20 pt no trilho. Nomeie cada destino e operação com uma descrição acessível. Mostre tooltip no ponteiro para ações representadas só por ícones. Os símbolos do app usam reconhecimento de ação e consistência de traço. Consulte o [mapeamento SwiftUI](swiftui.md#mapa-de-símbolos).

## Espaço, contornos e movimento

Use a escala **4, 8, 12, 16, 20, 24, 32 e 40 pt**. Reserve 4 e 8 pt para ícone, rótulo e agrupamentos compactos. Use 12 e 16 pt no interior dos componentes e 24 ou 32 pt entre regiões de trabalho. Controles com alvo mínimo de 32 pt usam 36 pt como padrão. Os raios são 6 pt para código no texto, 8 pt para controles, 10 pt para menus próprios, 12 pt para superfícies e blocos de código, 14 pt para cards, 18 pt para o compositor e 20 pt para o balão da pergunta.

A coluna da conversa tem até 800 pt, com margens de 32 pt, ou 20 pt em janela estreita. A pergunta ocupa até 80% dela. Entre pergunta e resposta há 40 pt: 12 pt da lista e 28 pt da linha de ações da mensagem.

Use 1 pt para bordas e 2 pt para foco, com afastamento de 3 pt quando couber. A ordem visual e a ordem de teclado precisam acompanhar as regiões da janela. Diferencie estados de foco, seleção, ocupação e desabilitado.

Use 120 ms para feedback pontual e 180 ms para transições curtas. Cada bloco novo da resposta surge uma vez, só em opacidade, em 600 ms. Em **Reduzir Movimento**, troque pulsos, ondas e deslocamentos por texto e indicadores estáticos. Use o toast de 3,6 s para confirmação breve. Quando uma mensagem exigir ação, mantenha o aviso no contexto. [Apple HIG, acessibilidade](https://developer.apple.com/design/human-interface-guidelines/accessibility)

## Terminologia e atalhos

| Situação | Texto ou comando |
|---|---|
| Começar uma conversa | **Nova sessão** |
| Campo vazio | **Escreva ou dite uma tarefa…** |
| Gravação em andamento | **Ouvindo…**, **Parar ditado** |
| Transcrição pronta | **Revise o texto antes de enviar.** |
| Envio do compositor | **Enviar**, `⌘ + Enter` no macOS e `Ctrl + Enter` na prévia. `Enter` insere nova linha. |
| Abrir seletor de agente e modelo | `⌘ + Shift + M` no macOS e `Ctrl + Shift + M` na prévia. |
| Fechar seletor | `Esc`. Devolva o foco ao seletor. |
| Sem resultado de busca | **Nenhum modelo encontrado.** |
| Item sem acesso | **Sem acesso a este item.** Inclua a origem e a próxima ação disponível. |
| Mudança de estado | **Concluir item**, **Reabrir**, **Executar pipeline**. Especifique o objeto quando houver risco de ambiguidade. |

Datas, plural, acentos e números seguem pt-BR. Mantenha nomes de produtos e modelos conforme a origem. Prefira objetos e ações concretos nos rótulos. Evite depender de abreviações em instruções e estados críticos.
