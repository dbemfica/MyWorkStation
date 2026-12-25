# Implementação nativa macOS em SwiftUI

Este guia transforma o sistema visual em um aplicativo macOS local instalável. Consulte [visão geral](README.md), [fundamentos](fundamentos.md), [componentes](componentes.md), [fluxos](fluxos.md), [validação](validacao.md) e [catálogo](catalogo.html). A fonte dos valores é [tokens.json](tokens.json).

## Projeto e arquitetura

Crie um alvo macOS App no Xcode, com `WindowGroup` para a janela principal. Organize em App, DesignSystem, Features (navegação, sessões, conversa, seletor), Domain, Services e Persistence. Gere `generated/WorkstationTokens.swift` e `generated/tokens.css` a partir de `design-system/tokens.json`. Inclua o Swift no alvo e use o CSS somente nas superfícies web. Não mantenha cópias manuais concorrentes dos valores. Garanta que o gerador preserve unidades e nomes semânticos e falhe em tokens ausentes.

Não há versão mínima de macOS estabelecida: decida-a no projeto e confira disponibilidade no SDK antes de compilar. Como proposta, macOS 14 simplifica o tratamento de teclado com `onKeyPress`. Se precisar de versões anteriores, isole essa funcionalidade atrás de verificação de disponibilidade e use um adaptador AppKit. Teste no mínimo escolhido e no macOS atual. Distribua inicialmente um `.app` local assinado conforme o ambiente. Para distribuição externa, planeje assinatura e notarização conforme o canal.

## Estrutura e geometria

Monte o trilho de 52 pt, o painel de sessões de 232 pt e a área de trabalho flexível lado a lado. Limite o painel entre 200 e 300 pt de acordo com o espaço disponível. O trilho troca a seção. O painel mantém seleção e rolagem próprias. O workspace apresenta conteúdo e compositor. Uma divisória arrastável atualiza a largura persistida, sem transferir foco ou seleção. Em janela estreita, preserve o trilho e permita recolher o painel por ação explícita. Use 720 × 520 pt como mínimo proposto e valide a adaptação definida nos fundamentos. Não use escala uniforme da interface inteira. `NavigationSplitView` é alternativa quando o comportamento adaptativo nativo atender a essas regras. Avalie suas colunas e recolhimento antes de adotá-lo ([Apple](https://developer.apple.com/documentation/swiftui/navigationsplitview)).

Ações têm altura mínima de 32 pt, normalmente 36 pt. Ícones usam 16 ou 20 pt. Os raios são 8 pt para controle, 12 pt para superfície e 18 pt para compositor. Separe essas medidas dos tamanhos de fonte e permita crescimento do texto. Componentes com título longo devem quebrar ou truncar com ajuda contextual, sem ocultar ações essenciais.

## Mapeamento e comportamento

| Necessidade | Implementação |
|---|---|
| Navegação e ações | `Button`, `List`, seleção por ID estável e comandos de menu. Estados visíveis de foco, hover, seleção e desabilitado. |
| Conversa | `ScrollView` com mensagens identificadas. Preserve posição ao receber conteúdo e ofereça retorno ao fim quando o usuário se afastar. |
| Composer | Editor multilinha com placeholder acessível, texto mantido por sessão e altura limitada com rolagem interna. `FocusState` coordena foco. Após envio, mantenha o foco no editor. Ao fechar o seletor, devolva-o ao botão que abriu o popover. |
| Caixa de seleção de modelo | `popover` ancorado ao botão. Uma busca no topo e lista de resultados. Use `sheet` para fluxos que precisem de mais espaço ou confirmação. |
| Avisos transitórios | Overlay acessível, discreto e temporizado. Erros que exigem ação permanecem até resolução e não dependem apenas de cor. |
| Integração de baixo nível | Encapsule AppKit em adaptador quando necessário para eventos do editor, sem espalhar dependência pela árvore de views. |

No compositor, use ⌘ + Enter para enviar e Enter para inserir quebra de linha. Não envie texto vazio nem durante composição de texto por método de entrada. Se `TextEditor` não permitir distinguir esses eventos de modo confiável no alvo escolhido, encapsule `NSTextView` via `NSViewRepresentable`, preserve seleção, undo e composição de entrada e intercepte apenas a combinação necessária. Disponibilize o mesmo envio por botão e comando de menu. `onKeyPress` só age quando a view tem foco e deve devolver eventos não tratados. Confira a disponibilidade no SDK ([Apple](https://developer.apple.com/documentation/swiftui/view/onkeypress(_:action:))).

O seletor abre com foco na busca. Disponha provedores à esquerda, modelos no centro e raciocínio à direita. Mostre velocidade no rodapé quando suportada. Normalize busca sem diferenciar maiúsculas ou acentos. Pesquise nome e fornecedor, mostre estado vazio e capacidades relevantes em texto acessível. Favoritar é ação separada da seleção. Persista IDs favoritos, mantenha o modelo selecionado identificável e não o altere ao navegar. Setas percorrem resultados, Enter seleciona, Escape fecha e restaura foco. Tab alcança busca, favoritos e itens. Reconcilie IDs removidos pelo provedor e apresente indisponibilidade sem perder preferências.

## Estado e integrações

Separe estado de domínio (sessões, mensagens, modelo selecionado), preferências persistentes (favoritos, largura da barra) e estado transitório por janela (popover, foco, busca, carregamento). Serviços devem expor contratos para catálogo de modelos, envio de mensagem, anexos e voz, com implementações simuladas determinísticas para previews e desenvolvimento. O fluxo de envio deve representar carregando, sucesso, erro e cancelamento. Não confunda dados simulados com respostas reais. Injete implementações nos limites das features e mantenha segredos fora dos tokens e da interface.

Solicite autorização de voz ao iniciar o ditado. Informe indisponibilidade e mantenha a entrada por texto acessível. `SFSpeechRecognizer` requer descrição de uso de reconhecimento no Info.plist e pode depender de rede. O microfone também exige autorização e descrição apropriadas. Atualize estado de UI na thread principal ao receber callbacks ([Apple: reconhecimento](https://developer.apple.com/documentation/speech/sfspeechrecognizer), [autorização](https://developer.apple.com/documentation/speech/sfspeechrecognizer/requestauthorization(_:))).

## Acessibilidade e localização

Todos os controles devem ter nome, valor e estado acessíveis. Não anuncie ícones decorativos. Garanta ordem coerente de VoiceOver, foco visível, operação integral por teclado e anúncio de erros e mudanças relevantes sem interromper leitura contínua. Associe rótulos a busca e composer. Explique capacidades sem depender de cor. Teste contraste, alto contraste, transparência reduzida e redimensionamento do texto efetivo no macOS. Dynamic Type não altera o tamanho de texto pelo ajuste do usuário no macOS. Não o trate como único teste de ampliação ([Apple](https://developer.apple.com/documentation/swiftui/environmentvalues/dynamictypesize)). Respeite `accessibilityReduceMotion`, removendo deslocamentos grandes e reduzindo transições ([Apple](https://developer.apple.com/documentation/swiftui/environmentvalues/accessibilityreducemotion)).

Externalize textos em catálogo de strings com pt-BR, incluindo plurais, estados vazios, erros e descrições de acessibilidade. Use formatação de datas e números sensível à localidade. Teste textos longos e caracteres acentuados.

## Mapa de símbolos

| Destino ou ação | SF Symbol sugerido | Nome acessível em pt-BR |
|---|---|---|
| Agentes | `sparkles` | Agentes |
| Entrada | `tray` | Entrada |
| Azure Boards | `rectangle.split.3x1` | Azure Boards |
| Teams | `person.2` | Teams |
| Azure Repos | `point.topleft.down.to.point.bottomright.curvepath` ou `folder` | Azure Repos |
| Pipelines | `play` | Pipelines |
| GitHub | Marca autorizada ou `folder` com distinção visual da origem | GitHub |
| Configurações | `gearshape` | Configurações |
| Nova sessão | `plus` | Nova sessão |
| Busca | `magnifyingglass` | Buscar modelos |
| Favorito | `star` / `star.fill` | Favoritar / Remover dos favoritos |
| Contexto | `paperclip` | Gerenciar contexto |
| Voz | `mic` / `stop.fill` | Ditar / Parar ditado |
| Envio | `arrow.right` | Enviar |

Confira a disponibilidade e a distinção visual no alvo escolhido. Ao usar um símbolo genérico de repositório, mantenha o tooltip e o nome de origem acessível. [SF Symbols](https://developer.apple.com/sf-symbols/)

## Fases de entrega e aceite

1. Gerar tokens, criar alvo e compilar uma janela vazia no macOS mínimo escolhido.
2. Montar três regiões e validar larguras, arraste, recolhimento, janela estreita e persistência.
3. Integrar dados simulados, composer e seletor. Validar foco, atalhos, seleção, favoritos e estados vazio/erro.
4. Implementar serviços reais apenas nos contratos necessários. Testar cancelamento e indisponibilidade.
5. Validar visualmente contra o catálogo, executar teclado e VoiceOver, localização pt-BR, contraste e movimento reduzido. Compilar configuração Release e instalar o `.app` em ambiente de teste.
