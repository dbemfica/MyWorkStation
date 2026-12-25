# Matriz de aceitação

Aplicar aos contratos de [fluxos](fluxos.md), [componentes](componentes.md), [fundamentos](fundamentos.md) e [SwiftUI](swiftui.md). Conferir [catálogo](catalogo.html), [visão geral](README.md) e [protótipo](../my-workstation.html). Executar em janela larga e estreita, com teclado e leitor de tela onde aplicável.

| ID | Preparação e ação | Resultado observável |
|---|---|---|
| NAV-01 | Visitar cada uma das sete seções e voltar | Conteúdo e seleção correspondem à seção. Estado anterior válido é restaurado. |
| NAV-02 | Redimensionar de 1240 × 840 para 720 × 520 pt, aumentar o texto e recolher/reabrir sessões | O trilho continua acessível, os controles decisivos ficam visíveis e a altura do campo deixa o histórico rolável. |
| SES-01 | Criar duas sessões, escrever rascunhos diferentes e alternar | Identidades, mensagens, contexto e rascunhos permanecem separados. |
| SES-02 | Iniciar envio em A, trocar para B e alterar modelo | Resultado aparece em A com modelo usado. Próximo envio usa nova seleção, execução anterior não muda. |
| CMP-01 | Enviar duas vezes rapidamente e simular falha | Uma tentativa ativa. Rascunho e erro recuperável permanecem visíveis. |
| CMP-02 | Acionar ditado sem implementação real | Controle informa indisponibilidade. Nenhum texto simulado aparece como transcrição. |
| CMP-03 | Inserir duas linhas com Enter e enviar com ⌘ + Enter | A primeira ação quebra a linha. A segunda envia uma vez, com foco coerente. IME ativo e texto em branco mantêm o envio bloqueado. |
| CMP-04 | Testar permissão negada, parar ditado e revisar texto com o serviço disponível | O estado mostra a ação possível, a transcrição fica editável e o envio depende de uma ação explícita. |
| MOD-01 | Abrir modelo pelo botão e atalho, buscar Codex ou Claude, pressionar Esc | A busca recebe foco. O resultado vazio é identificável. Esc restaura foco no invocador. |
| MOD-02 | Alternar agentes, marcar favoritos, escolher esforço e trocar para modelo sem ajuste | Favorito persiste sem trocar seleção. Cada sessão guarda suas opções. Só aparecem capacidades válidas para o modelo escolhido. |
| CTX-01 | Anexar e remover contexto antes do envio | Tipo, origem e nome são identificáveis. Mensagem enviada conserva instantâneo usado. |
| INB-01 | Marcar um item lido e atribuir outro em origens distintas | Apenas alvo confirmado muda. Erro preserva estado e oferece recuperação. |
| TM-01 | Enviar mensagem, perder resposta e tentar novamente | Envio repetido é bloqueado durante pendência. Estado é consultado antes de repetir. Se indeterminado, risco de duplicação e decisão explícita aparecem. |
| WRK-01 | Editar item e alterar estado com opções disponíveis | Identidade e valores são claros. Sucesso só aparece após confirmação. Opções não fornecidas não são inventadas. |
| WRK-02 | Alterar mesmo item remotamente durante edição | Conflito mostra versão atual, preserva rascunho e oferece revisão ou descarte. |
| RUN-01 | Executar, cancelar ou repetir uma execução disponível | Confirmação identifica alvo e ação. Operação e resultado pertencem à execução correta. Ações sem capacidade ou permissão não são oferecidas como executáveis. |
| PR-01 | Aprovar ou mesclar PR de cada origem | Confirmação identifica repositório, número e ramos. Cancelamento nada altera. Sucesso requer resposta confirmada. |
| ERR-01 | Simular carregamento, vazio, offline, parcial, negação e erro | Estados são distinguíveis, origem e recuperação são claros. Cache mostra idade e não parece atualização atual. |
| RES-01 | Reiniciar com dados existentes válidos e com dados inválidos | Dados válidos restauram sem envio repetido. Dados inválidos geram aviso e recuperação sem sobrescrita silenciosa. |
| ACC-01 | Navegar por teclado, inclusive diálogos, em ambas larguras | Foco visível e ordem lógica. Controles nomeados. Diálogo acessível e foco retorna ao acionador. |
| ACC-02 | Ativar Reduzir Movimento e usar leitor de tela | Transições não essenciais são reduzidas. Estado, erros e progresso são anunciados sem depender de cor. |
| CHAT-01 | Abrir uma conversa com títulos, código, link, tabela larga e anexos em janela estreita e ampla | A coluna não passa de 800 pt, a tabela rola em si mesma, o código mantém a altura da linha e a cópia devolve o texto original. |
| CHAT-02 | Ativar Reduzir Transparência e Aumentar Contraste | O balão fica opaco, o fundo perde o gradiente e os contornos ficam mais visíveis. |
| FUT-01 | Quando múltiplas contas e projetos forem suportados, usar IDs iguais em origens distintas | Dados e ações permanecem isolados por conta, projeto e origem. |
