# Várias contas do mesmo agente

Em **Configurações → Conectores**, os agentes compatíveis aceitam mais de uma conta, como Pessoal e Empresa. A conta é escolhida no seletor de modelos, ao iniciar a conversa ou no meio dela, e a tela **Uso** mostra a cota e o consumo de cada uma.

## Quem já usa o app

- A conexão que já existe vira a conta **Principal**, sem novo login nem conversão. As conversas, os favoritos e o consumo antigos continuam valendo.
- Enquanto nenhum agente tem uma segunda conta, o seletor e os conectores ficam como antes, mais o botão **Adicionar conta**. Quando um agente ganha a segunda, o seletor passa a mostrar o nome da conta abaixo de todos os agentes.
- Ao voltar ao primeiro plano, o app relê só o login dos agentes conectados. Alternar de janela várias vezes em 10 segundos gera no máximo mais uma leitura. Uma falha nessa leitura não desconecta ninguém. Com uma conta só, nem um login encerrado no Terminal muda o estado: o turno seguinte avisa.

## Como funciona

- Cada conta adicional é uma pasta de perfil da própria CLI. O login é o oficial, feito pela CLI, que também guarda as credenciais. O app não lê, copia nem salva credencial.
- A conta principal é o perfil padrão da CLI, o mesmo usado no Terminal. O app não o altera.
- A conversa continua na mesma conta até o usuário escolher um modelo de outra. A troca vale para o próximo turno e leva o histórico.
- O seletor avisa, antes da escolha, que a outra conta vai receber o histórico. Quem não quer isso pode abrir uma conversa nova com ela, sem o histórico.
- O cabeçalho de cada turno mostra o modelo e o esforço usados no envio. Quando o agente tem mais de uma conta, mostra também o nome da conta.
- Uma conta sem conexão bloqueia o envio. Nenhum turno vai para outra conta por conta própria.
- Se o login de uma conta mudar fora do app, a cota lida é descartada e o próximo turno espera a confirmação, mesmo que a troca só seja notada no envio. A confirmação fica acima do compositor e em **Configurações → Conectores**, também com uma conta só. Enquanto isso, só funcionam os comandos que não enviam nada ao agente, como `/fork` e `/plan off`.
- Remover uma conta desfaz só o vínculo no app. O login, a pasta e o histórico de uso continuam.
- O nome, a identidade e a pasta da conta ficam no estado local e saem das mensagens de erro salvas na conversa.

## Troca de agente ou de conta

**A conversa só muda de agente ou de conta quando o usuário pede.** `AgentSwitchRuleTests` trava a regra.

- Agente desconectado, conta expirada, login trocado ou lista de modelos incompleta bloqueiam o envio. O rascunho e a fila esperam, e nada vai para outro agente.
- O usuário troca de agente ao escolher um modelo dele no seletor. A troca de conta do mesmo agente funciona igual. As duas ficam registradas na conversa.
- Cada conta mantém a própria sessão nativa, e a volta a ela leva só o que falta. Uma conta não abre a sessão da outra, porque cada perfil tem a sua pasta.
- Ao voltar a um agente, vale a última conta dele na conversa. Veja [troca-de-agente.md](troca-de-agente.md).
- A mensagem na fila fica presa ao agente e à conta escolhidos quando ela foi escrita.
- Paralelo e delegação usam outros agentes em sessões ligadas, sem mudar a conversa de origem.
- Uma conversa que ainda não tem modelo, como a da primeira abertura do app, recebe o primeiro disponível.
- **O login é conferido antes de cada turno e de cada texto auxiliar.** Se mudou no Terminal, nada é enviado, o texto volta ao rascunho ou à fila, e o app pede a confirmação. `TurnLoginCheckTests` trava isso.
- Se o login não puder ser lido, nada é enviado. Basta enviar de novo.
- A conferência não vale para agentes que não informam a identidade, como o OpenCode. Um turno já em andamento, inclusive o que recebe uma orientação, continua no processo em que começou.

## Execução em paralelo

Em **Todos os agentes conectados**, cada agente recebe um pedido na conta já usada na conversa. Para um agente novo, vale a conta padrão. Se alguma conta necessária estiver indisponível, o app mostra os destinos disponíveis e pede confirmação antes de enviar. Cancelar preserva o rascunho.

Se a conta da própria conversa estiver indisponível, os envios saem em sessões ligadas, e a conversa mantém o agente e o rascunho. Com um agente só, a opção fica desabilitada.

## Textos auxiliares

O modelo fixo das Configurações roda na conta da conversa. Se só outra conta do mesmo agente oferece esse modelo, vale o modelo da conversa.

## Isolamento por agente

| Agente | Versão conferida | Variável do perfil | Observações |
| --- | --- | --- | --- |
| Claude Code | 2.1.358 | `CLAUDE_CONFIG_DIR` | `HOME` não muda. |
| Codex | 0.179.0 | `CODEX_HOME` | O perfil novo nasce com `cli_auth_credentials_store = "keyring"`. Uma configuração existente não é alterada. |
| GitHub Copilot | 1.0.129 | `COPILOT_HOME` | Sem login próprio, a CLI usa o do `gh`. O app consulta `auth.getStatus` e recusa esse login numa conta adicional, antes de cada turno. |
| OpenCode | 2.6.6 | `XDG_DATA_HOME` e `XDG_STATE_HOME` | Um perfil pode reunir logins de vários fornecedores, por isso não aparece como uma identidade única. `auth` e `stats` rodam com `--standalone`. As variáveis também chegam aos comandos que o agente executa. |
| Antigravity | 1.6.3 | Nenhuma | Uma conta só. Veja abaixo. |

A conferência usou perfis vazios, sem login e sem chamar modelos. **O uso simultâneo e a troca entre duas contas reais ainda precisam ser conferidos à mão em cada agente.**

## Cota e consumo

| Agente | Cota | Total de tokens |
| --- | --- | --- |
| Claude Code | Sim | Não informa |
| Codex | Sim | Da conta, pelo serviço |
| GitHub Copilot | Sim, com requisições | Não informa |
| OpenCode | Não informa | Do histórico local do perfil |
| Antigravity | Sim | Não informa |

- A cota fica só em memória. Se a leitura falha, o último valor continua na tela com um aviso.
- Percentuais de cota nunca são somados entre contas.
- **Neste app** conta só as conversas do My Workstation. **Na conta** é o total informado pelo serviço.
- O filtro usa os registros de cada turno. Uma conversa que passou por dois agentes aparece em cada um com a parte dele.
- O consumo gravado antes das contas aparece como **Sem conta identificada** e entra no total.

## Antigravity: por que uma conta só

Investigação com `agy` 1.6.3, em pastas temporárias vazias e sem chamar modelos:

| Pergunta | Resultado |
| --- | --- |
| Duas pastas mantêm dois logins? | Não. O login fica no Keychain, e pastas diferentes em `--gemini-dir` encontram a mesma entrada. |
| Dá para consultar estado e cota de cada pasta? | Não. `agy login --status` e `agy usage` recusam `--gemini-dir` e terminam com código 2. |
| Dois processos simultâneos usam cada um a sua conta? | Não há como: como o login é o mesmo, os dois usariam a mesma conta. Não foi testado com turnos reais. |

Se uma versão futura separar o login por pasta, o suporte pode ser reavaliado.

## Incluir outro agente

Implemente `AgentAccountsPort` no conector e declare `multipleAccounts` em `AgentRuntimeCapabilities` só depois de confirmar que o login, o estado e a cota ficam separados por pasta. O ambiente do perfil fica em `AgentProfile` e vale para todos os processos da conta.
