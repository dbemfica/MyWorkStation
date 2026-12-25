# Design system de My Workstation

**Versão 0.1.0 · macOS · tema escuro · português do Brasil**

My Workstation é uma estação de trabalho local centrada em agentes. O campo de mensagens fica em primeiro plano. A faixa de navegação, a lista de sessões e os vínculos com as integrações mantêm o contexto ao alcance. O design system especifica a interface para a implementação em SwiftUI.

## Por onde começar

| Preciso de… | Arquivo |
|---|---|
| Ver os componentes e experimentar as interações | [Catálogo interativo](catalogo.html) |
| Conferir a composição e os comportamentos de referência | [Protótipo HTML](../my-workstation.html) e [mockup da sidebar](../mockups/04-sidebar-compacta.png) |
| Definir cor, tipografia, medidas de janela e estados | [Fundamentos](fundamentos.md) |
| Implementar anatomia, variantes e eventos de componentes | [Componentes](componentes.md) |
| Entender fluxos entre agentes e integrações | [Fluxos](fluxos.md) |
| Levar o sistema visual e os padrões para macOS | [Guia SwiftUI](swiftui.md) |
| Conferir critérios de aceitação | [Matriz de validação](validacao.md) |
| Consumir os valores em código | [Fonte JSON](tokens.json), [SwiftUI](generated/WorkstationTokens.swift) e [CSS](generated/tokens.css) |

Abra `catalogo.html` no navegador. Os exemplos funcionam localmente e incluem dados fictícios para testar estados sem credenciais. A implementação nativa usa os contratos deste diretório. O HTML de referência demonstra a experiência, com agentes, voz e integrações simulados.

## Decisões desta versão

- A primeira vista é **Agentes**. A navegação global é uma faixa vertical só de ícones. Ao lado, cada sessão exibe a tarefa primeiro e depois agente, projeto e estado.
- O compositor concentra texto, ditado, contexto, seletor de agente/modelo e envio. O seletor reúne busca, provedores, favoritos e as opções oferecidas pelo modelo.
- A combinação de trilho, painel, conversa e estados semânticos orienta as demais áreas. Azure Boards, Teams, Azure Repos, Pipelines e GitHub mantêm a terminologia de origem.
- Os tamanhos em pontos, indicadores de foco e regras adaptativas deste diretório são a base proposta para o app. O protótipo usa proporções web para apresentar a ideia.
- A versão mínima de macOS e as permissões reais de cada integração serão definidas quando os serviços forem implementados.

## Atualizar os tokens

Edite `tokens.json` na raiz deste design system, rode os comandos desta pasta e revise as exportações junto da mudança. O gerador usa a biblioteca padrão do Python.

```sh
python3 gerar_tokens.py
python3 gerar_tokens.py --check
```

Em componentes novos, use o token semântico correspondente ao papel visual. Registre mudanças de contrato no documento afetado e atualize o exemplo do catálogo quando a mudança for visível. Valide a largura mínima, teclado, contraste e VoiceOver antes de considerar o componente pronto. Registre os estados de erro e recuperação junto do caminho de sucesso.

## Sequência de implementação

1. Adicione os tokens SwiftUI ao alvo macOS e implemente a janela, o trilho, o painel de sessões e os estilos primários.
2. Implemente chat, compositor, seletor e ditado simulado. Valide preservação de rascunho, alternância de sessões e foco.
3. Reuse listas, filtros, badges e detalhes nas integrações fictícias. Valide Entrada, Boards, Teams, PRs e pipelines.
4. Conecte os serviços reais conforme capacidades e permissões. Valide latência, operação em andamento, falha parcial e reabertura do app.
