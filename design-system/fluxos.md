# Contrato de fluxos

Este documento especifica a experiência nativa desejada a partir do [protótipo](../my-workstation.html). Dados e ações demonstrados nele são simulados e não comprovam integrações. Consulte [visão geral](README.md), [componentes](componentes.md), [fundamentos](fundamentos.md), [SwiftUI](swiftui.md) e [catálogo](catalogo.html).

## Navegação e sessão

A navegação oferece Agentes, Entrada, Azure Boards, Teams, Azure Repos, Pipelines e GitHub. Selecionar uma seção altera o conteúdo principal e indica a seleção. Voltar à seção restaura sua seleção e rolagem quando ainda válidas. A lista de sessões mantém a sessão ativa identificável. Criar sessão abre uma sessão vazia com identificador estável, projeto e modelo explícitos. Alternar preserva mensagens, contexto e rascunho por sessão. Uma operação em andamento continua vinculada à sessão original, inclusive ao navegar. Seu resultado nunca aparece em outra sessão.

O compositor preserva texto até envio confirmado ou descarte explícito. Enviar desabilita envio duplicado enquanto pendente e apresenta progresso, resultado ou erro com recuperação. A seleção de modelo afeta o próximo envio. Mudar durante uma execução não altera a execução já iniciada, cujo modelo permanece visível. A ação de ditado do protótipo é simulada: na implementação, apresentar como indisponível até haver captura real, permissão de microfone e transcrição implementadas. Não inserir texto fictício como se fosse transcrito. Contexto anexado identifica tipo, nome e origem, permite remoção antes do envio e registra o instantâneo utilizado em cada mensagem. Itens indisponíveis são assinalados, sem remoção silenciosa.

Revisões exibem origem, alvo, estado e conteúdo disponível. Abrir uma revisão não significa aprová-la. Ações de aprovação e mesclagem exigem identidade da revisão e confirmação explícita, respeitam capacidades e permissões disponíveis e atualizam o estado somente após resposta confirmada.

## Entrada e integrações

Entrada apresenta origem, identidade, estado de leitura e atribuição por item. Abrir item mostra detalhes. Marcar lido ou alterar atribuição atualiza apenas a origem correspondente após confirmação, ou mostra pendência e erro recuperável. Contagens derivam dos itens efetivamente conhecidos por origem. Dados parciais são identificados. Teams apresenta conversa e destinatário claramente. Enviar mantém rascunho até confirmação, bloqueia cliques repetidos e associa identificador local estável à tentativa. Se o resultado for desconhecido, consultar o estado disponível antes de repetir. Se não for possível verificar, informar risco de duplicação e exigir decisão explícita. Não prometer idempotência do serviço.

Azure Boards e GitHub Issues exibem origem, projeto/repositório, identificador e estado. Edição e mudança de estado mostram valores atuais e propostos, validam campos conhecidos e preservam rascunho em erro. Não presumir transições ou campos suportados: oferecer apenas opções fornecidas pela integração. Em conflito de versão, conservar a edição, apresentar versão atual e permitir revisar novamente ou descartar.

Pipelines e GitHub Actions são execuções, distintas de itens de trabalho: listar estado, origem e execução identificável. Executar, cancelar ou repetir somente quando a integração oferecer a ação e a permissão. Confirmação nomeia projeto, pipeline/workflow, execução quando aplicável e ação. Progresso e resultado ficam associados à operação. Azure Repos e GitHub PRs exibem repositório, número, origem/destino e revisão. Aprovar ou mesclar requer confirmação com esses dados e pré-condições informadas pelo serviço. Em resultado desconhecido, atualizar estado antes de oferecer nova tentativa.

## Estados e continuidade

Cada área distingue carregando, vazio confirmado, sem conexão, dados parciais, acesso negado e erro. Exibir última atualização quando houver dados em cache, origem afetada e ação de recuperação. Nunca apresentar cache como atualização confirmada. Ações remotas indisponíveis offline permanecem desabilitadas com explicação. Rascunhos locais continuam editáveis. Confirmações destrutivas ou de efeito externo nomeiam alvo e consequência, oferecem cancelar como saída segura e não dependem apenas de cor.

Persistir seleção, sessões, rascunhos, contexto e preferências localmente com versão de esquema. Restaurar por identificador após reinício sem repetir operações externas. Dados antigos válidos são migrados sem perda. Dados inválidos ou inacessíveis produzem aviso e recuperação segura. Não persistir segredos em dados de interface. Múltiplas contas e projetos são evolução futura: quando suportados, toda identidade e cache deve incluir conta e projeto. Não mesclar itens por número isolado.
