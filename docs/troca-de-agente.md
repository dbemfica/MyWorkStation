# Troca de agente na mesma conversa

Ao trocar de agente, ou de conta do mesmo agente, a conversa continua. Cada conta mantém a própria sessão nativa, e a volta a ela a retoma, levando só o que ela ainda não viu.

| Turnos | Agente | O que ele recebe |
| --- | --- | --- |
| 1 e 2 | Codex | Só os pedidos. |
| 3 | Claude Code | Sessão nova, com o histórico de 1 e 2. |
| 4 | Claude Code | Só o pedido. |
| 5 | Codex | A sessão de antes, com 3 e 4. |
| 6 | Claude Code | A sessão de antes, com 5. |

Entre duas contas do mesmo agente vale o mesmo: a conta nova começa uma sessão com o histórico, e a volta retoma a de antes.

Trocar o modelo na mesma conta não reenvia nada. A conversa só muda de agente ou de conta quando o usuário pede: veja [contas-de-agentes.md](contas-de-agentes.md#troca-de-agente-ou-de-conta).

## O que o usuário vê

- Um aviso na conversa diz se mudou o agente ou a conta e se o próximo turno retoma uma sessão ou começa outra. Depois da entrega, ele mostra o agente, a conta, quantas mensagens foram e quantas ficaram de fora.
- Trocar e voltar sem enviar nada remove o aviso.
- A mensagem na fila vai ao agente e à conta escolhidos quando ela foi escrita. Se não for o selecionado, a fila mostra o nome dele. Com esse agente bloqueado, ela espera.
- O indicador de contexto é o do agente selecionado. O consumo fica com a conta de cada turno.

## O que vai no histórico

`HandoffPlanner`, no `Domain`, escolhe. A mesma conversa dá sempre a mesma seleção.

- **Entram:** mensagens do usuário e dos agentes, com as citações e os itens anexados a elas, arquivos alterados, comandos (título e estado) e o plano em aberto.
- **Falhas:** os três comandos mais recentes que falharam e não deram certo depois levam também o fim da saída, até 1.000 caracteres. As outras falhas, inclusive de ferramentas e de arquivos, vão só com o estado e o código, se houver.
- **Saída longa:** acima de 64 KiB, o app guarda o começo e os últimos 8 KiB. Se o fim não foi guardado, como nas conversas antigas, o texto diz que ele está indisponível e não mostra o começo como resultado.
- **Não entram:** avisos do app, mensagens que falharam ou ainda estão na fila, raciocínio, saída das demais ações, comandos `!` do usuário, conteúdo de anexos e tudo antes do último `/clear`.
- **Limite:** 48.000 caracteres no texto. Com pouco espaço livre no destino, o limite diminui até 1.500. A mensagem atual e os anexos dela saem antes da conta.
- **Prioridade:** o pedido inicial, a última instrução, a última resposta e o plano, inteiros sempre que couberem juntos. Depois, arquivos e falhas. Por fim, o restante, do mais novo ao mais antigo.
- **Cortes:** uma mensagem intermediária com mais de 4.000 caracteres perde o miolo e mantém o começo e o fim.
- Se arquivos foram alterados no trecho, o texto pede ao agente que os leia de novo antes de editar.
- O trecho vai delimitado como registro, e não como pedido. As ações, a saída das falhas e o que foi anexado às mensagens (citações, comentários, itens, arquivos e nomes de anexos) passam por `CredentialRedaction`, antes de qualquer corte. O que a pessoa e os agentes escreveram vai como está.
- Nenhuma autorização de ferramenta acompanha a troca.

O que não coube conta como omitido e não é cobrado na volta seguinte.

## Quando a sessão nativa deixa de valer

| Ação | Efeito |
| --- | --- |
| `/clear` | Descarta a sessão de todos os agentes e fecha os processos. O que foi limpo não volta em nenhuma troca. |
| Editar ou desfazer uma mensagem | Descarta só as sessões que já tinham visto o trecho removido. |
| Mudar a pasta | Descarta as da pasta anterior. |
| Compactar | Não afeta os outros agentes: o histórico local continua completo. |
| Copiar a conversa | A cópia bifurca a sessão do agente selecionado até onde ela conhece a conversa e leva o restante. |

## Entrega

Cada envio com histórico tem um registro (`HandoffRecord`) com destino, IDs e estado, sem o texto. Ele é gravado no disco **antes** do envio. Se a gravação falhar, nada sai e o texto volta ao compositor.

O histórico é montado fora da thread principal, a partir de uma cópia da conversa no momento do envio. Trocar de agente durante o preparo vale para o turno seguinte. Se a conversa for interrompida ou mudar de pasta nesse meio-tempo, nada sai e o texto volta ao compositor.

| Estado | Quando |
| --- | --- |
| `delivered` | O agente confirmou. |
| `failed` | Nada chegou: a falha veio antes do envio, ou o agente recusou. |
| `uncertain` | O pedido saiu e a confirmação não veio, por queda, tempo esgotado ou fechamento do app. |

Com a entrega incerta, o app não repete nada sozinho. A mensagem fica com **Tentar novamente**, e o reenvio avisa o agente de que um trecho pode se repetir.

Se o agente responder que a sessão não existe mais, o app começa outra na mesma conta, com o histórico daqui, uma única vez. Queda e tempo esgotado nunca contam como essa resposta.

## Por conector

| Agente | Confirma o recebimento | Sessão que não existe | Como leva o histórico |
| --- | --- | --- | --- |
| Claude Code | Primeiro conteúdo do turno | `resume_target_not_found` | No texto |
| Codex | Turno aberto no servidor | `no rollout found`, `thread not found` ou `invalid session id` | Mensagens na thread, por `thread/inject_items`. Sem o método, no texto. |
| GitHub Copilot, OpenCode e Antigravity | Primeiro conteúdo ou fim do `session/prompt` | Código -32002, "session not found", "invalid session id" ou agente sem `loadSession` | No texto |

Limites conhecidos:

- As respostas de erro foram conferidas em perfis vazios, sem login, no Claude Code 2.1.358, no Codex 0.179.0 e no OpenCode 2.6.6. As do Copilot e do Antigravity seguem a especificação do ACP e não foram conferidas na CLI. Com outra frase de erro, o turno falha e o texto volta ao compositor, sem abrir sessão nova.
- No Codex, se o pedido falhar depois da injeção, o histórico já conta como entregue. O reenvio leva só o pedido.
- Conversas salvas antes desta versão guardam só a sessão do último agente usado. Voltar a uma versão anterior do app perde as referências das sessões, não as mensagens.

## Onde fica no código

- `AgentHandoff.swift` (`Domain`): vínculo de cada conta (`ProviderSessionBinding`), seleção, texto e registros.
- `SessionsController+Handoff.swift` (`Application`): preparo, gravação, confirmação e recusa.
- `AgentEvent.delivery`: o que cada conector informa sobre a entrega, só quando o pedido tem `reportsDelivery`.

`AgentMatrixTests` percorre as 20 direções entre os cinco agentes, com sessão retomada, app reaberto e sessão perdida. `AccountSwitchTests` cobre os mesmos casos entre duas contas do mesmo agente. `HandoffBudgetTests` confere que digitar e receber texto não montam histórico e que um preparo obsoleto não é enviado.
