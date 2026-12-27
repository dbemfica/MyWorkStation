# Refinar um card antes de executar

Ao escolher uma issue do GitHub ou um card do Azure Boards no menu `#`, o compositor oferece **Refinar antes de executar**. O app lê o card, o agente analisa o projeto em modo de planejamento, tira dúvidas e entrega uma especificação. A implementação só começa depois de **Aprovar e implementar**. O envio comum não muda.

## O que é lido

- Título, descrição, critérios de aceite, estado, tipo, comentários e a lista de anexos. O conteúdo dos anexos não é baixado.
- Limites: 100 KB de texto, os 50 comentários mais recentes e 20 anexos. O que ficou de fora aparece na aba **Refinamento**.
- Os comentários e a lista de anexos não são salvos no estado do app. O card é enviado ao agente escolhido, marcado como dado de terceiros.

## O que protege o projeto, e o que não protege

O refinamento **não é um isolamento completo**.

| Agente | Edições de arquivo | Comandos |
| --- | --- | --- |
| Claude Code | O app recusa as ferramentas de edição, também as dos subagentes. | Seguem as regras do modo de planejamento e, quando pedem permissão, esperam você. |
| Codex | O app recusa as alterações de arquivo submetidas a aprovação, também as dos subagentes. | O mesmo. |
| GitHub Copilot, Antigravity e OpenCode | O app recusa as edições que o agente submete em planejamento. | O mesmo. |

- A recusa só alcança o que o agente submete ao app. **Um comando que você aprovar pode alterar arquivos**; o cartão de aprovação avisa isso e não oferece aprovar para a sessão inteira.
- Num repositório Git, o app compara os arquivos com o início do refinamento e lista os que mudaram. Nada é revertido, porque a mudança pode ser sua. Fora de um repositório não há comparação, e o cartão diz isso.

## Antes de implementar

O app relê o card. Mudança no título, na descrição, nos critérios ou no estado bloqueia a aprovação até **Recarregar e revisar**. Comentários novos só pedem uma escolha. A conta precisa ser a mesma que leu o card.

## Atualizar o card

**Atualizar card original** é opcional e não depende da aprovação. A folha mostra o destino, o texto editável e a diferença. Só a descrição muda: um bloco entre marcadores, no fim, trocado a cada atualização. Caminhos locais são retirados, e texto com o título ou o link de outro card citado na sessão é barrado.

- **GitHub:** os marcadores são comentários HTML, que não aparecem na página. O `gh` não oferece gravação condicional. O app relê a issue logo antes de gravar, mas uma edição feita por outra pessoa nesse intervalo de instantes pode ser sobrescrita; o histórico de edições do GitHub guarda o texto anterior.
- **Azure Boards:** o bloco vai para o campo de onde veio a descrição, no formato que ele já usa (HTML ou Markdown). O serviço recusa a gravação se a revisão mudou. Os marcadores ficam visíveis, porque a documentação não garante que comentários HTML sejam preservados.
- Se um marcador faltar ou se repetir, o app não grava. Corrija ou apague os marcadores no card.
- Se a resposta se perder, **Verificar no card** procura o bloco antes de permitir outra tentativa.
