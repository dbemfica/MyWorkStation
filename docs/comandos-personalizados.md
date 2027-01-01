# Comandos personalizados

Em **Configurações → Comandos**, a pessoa salva um prompt com um nome e o usa no compositor como `/nome`. O comando vale para todas as conversas, agentes e contas.

## Cadastro

- **Nome:** letras, números, hífen e sublinhado, com até 64 caracteres. A barra é opcional. Maiúsculas não diferenciam nomes, e os nomes dos comandos do app são reservados.
- **Prompt:** o que for digitado depois do comando entra no fim, separado por uma linha em branco.
- **Antes e Depois:** etapas que rodam em volta do prompt, na ordem da lista. Podem ser outros comandos personalizados, comandos anunciados por um agente ou, do app, `/clear`, `/compact`, `/context` e `/restart`. Os do app não recebem argumentos.
- Ciclos são recusados, com a sequência de nomes. O total, com os comandos aninhados abertos, é de até 50 etapas.
- As etapas apontam para o comando pelo ID: renomear não quebra nada. Um comando em uso só é removido depois que as referências saem.
- Se uma versão nova do app passar a usar um nome, o comando do app vence, e a seção mostra o conflito.

Prompts e argumentos ficam nas preferências locais, sem criptografia própria. O formulário avisa para não incluir credenciais.

## Menu `/`

A ordem é app, personalizados e agente, sem nomes repetidos. Só os do agente são limitados, a 12. Escolher um personalizado insere `/nome ` para completar.

## Execução

1. No envio, o comando vira uma cópia com todas as etapas abertas, o contexto, os anexos, o agente, a conta e o modelo. Mudanças no cadastro não afetam essa cópia, nem na fila.
2. Todas as etapas são conferidas antes da primeira. Se uma estiver bloqueada, nada é enviado e o texto continua no compositor. Se o bloqueio surgir depois, mas antes de a primeira etapa sair, o texto e os anexos voltam ao compositor, ou o item volta ao começo da fila.
3. A conversa é gravada e as etapas rodam uma por vez. Contexto e anexos vão só com o prompt principal.
4. A próxima etapa espera o agente aceitar o turno e terminá-lo com sucesso, inclusive as tarefas em segundo plano. Uma conclusão sem aceite para a sequência.

Uma etapa de agente só roda se o comando foi anunciado para a mesma conta: nesta conversa ou, sem anúncio nela, em outra da mesma pasta. Mudar a pasta da conversa ou do projeto descarta os anúncios, e a etapa fica bloqueada até o agente anunciar de novo. Uma etapa de outro agente bloqueia a sequência: o app nunca troca de agente ou de conta sozinho.

Escolher outra conta no meio vale para as próximas mensagens: as etapas seguem na conta do envio. Se essa conta tiver ou começar um trabalho próprio ou em segundo plano, que o app deixa de acompanhar, a sequência para.

Falha, interrupção, pergunta sem resposta e plano ou aprovação à espera de decisão param a sequência. O que já terminou fica na conversa, um aviso diz em qual etapa parou, e a fila espera a pessoa. Nada é reenviado. Fechar o app no meio tem o mesmo efeito. Num comando sem etapas, uma pergunta ou um plano pendente também segura a fila, até o próximo envio.

## Na conversa

- Sem etapas, o comando é uma mensagem comum, com o texto digitado.
- Com etapas, a mensagem da pessoa fica no topo e cada etapa ganha uma linha, como "Etapa 1 de 3 · Antes · /clean". Essas linhas não podem ser editadas nem repetidas.
- Durante a sequência, a sessão fica em "Trabalhando", e novos envios entram na fila, sem orientar a etapa em andamento. O aviso de conclusão sai uma vez, no fim.
