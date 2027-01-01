# Ritmo da interface

O app publica, anima e consulta menos quando a janela não está em uso. Nenhum trabalho dos agentes, comandos ou terminais para: muda só quando a tela fica sabendo. Não há preferência para isso.

## Estados da janela

| Estado | Quando |
| --- | --- |
| Em foco | App ativo, e a janela, ou uma folha dela, recebe o teclado |
| Visível | Alguma parte à vista, sem foco |
| Encoberta | Aberta, mas o macOS informa que nada dela está à vista |
| Oculta | App oculto, janela minimizada ou fechada |

`WindowActivityMonitor` acompanha as janelas pelos avisos do AppKit, sem consulta periódica. O macOS decide quando informa que uma janela está encoberta. Sem esse aviso, ela conta como visível.

## Intervalos

| Trabalho | Em foco | Visível | Encoberta | Oculta |
| --- | ---: | ---: | ---: | ---: |
| Texto, uso e saída dos agentes | 33 ms | 250 ms | 1 s | Na volta |
| Comandos do usuário e terminal | 50 ms | 250 ms | 1 s | Na volta |
| Blocos da resposta | 400 ms | 800 ms | Na volta | Na volta |
| Bloco incompleto, após silêncio | 800 ms | 1,6 s | Na volta | Na volta |
| Duração no card e no turno | 1 s | 5 s | Suspenso | Suspenso |
| Tempo do ditado | 1 s | 1 s | Suspenso | Suspenso |
| Idade dos dados do Dashboard | 60 s | 60 s | Suspenso | Suspenso |
| Consulta do Git | 3 s | 15 s | Suspensa | Suspensa |
| Conferência de prazos do Dashboard | 60 s | 60 s | Suspensa | Suspensa |
| Captura do espelho de dispositivo | 2 s | 5 s | Suspensa | Suspensa |
| Animações automáticas | Sim | Não | Não | Não |

A tabela do código é `RefreshPace`.

## Qual janela conta

- **Dados** seguem a janela mais ativa do app.
- **Blocos da resposta** seguem a janela mais ativa entre as que mostram a conversa.
- **Relógios e animações** seguem a própria janela.
- **Consultas** seguem a janela mais ativa entre as que usam o recurso. Dois painéis do mesmo dispositivo dividem a captura.

## O que é sempre imediato

Aprovação, pergunta, plano, falha, cancelamento e conclusão chegam na hora, depois do texto que veio antes. O mesmo vale para avisos, limites da conta, fim de comando e entrada do teclado. Comandos do Git e **Atualizar** não esperam o ritmo.

Salvar, copiar, ouvir, citar, copiar a conversa e anexar saída usam tudo o que já chegou, mesmo que a tela ainda não mostre.

## Na volta

- Cada fluxo com novidade atualiza a tela uma vez, já com o valor atual. As etapas intermediárias não aparecem.
- O que chegou fora do foco aparece sem animação.
- Quem lia acima do fim continua onde estava. Quem estava no fim continua no fim.
- O Dashboard confere os prazos uma vez. Git e espelho consultam só se o prazo venceu ou se não há resultado.
- Captura do espelho interrompida ou atrasada é descartada.

## Custo do indicador em execução

O status **Trabalhando** fica na tela durante todo o turno. Ele pulsa com `PulsingSymbol`, que anima só a opacidade de uma camada do Core Animation, fora da thread principal. Com `symbolEffect(.pulse)`, cada quadro refazia o layout da janela e atualizava o grafo do SwiftUI.

CPU da thread principal sem texto novo, em 4 s, numa janela fora da tela, sem acessibilidade e em Debug (2027-01-01, macOS 27.3):

| Caso | Com `symbolEffect` | Sem animação | Com `PulsingSymbol` |
| --- | ---: | ---: | ---: |
| App, sessão em execução | 77% a 81% | 0,5% | 0,7% |
| App, sessão concluída | 0,1% | — | 0,1% |
| Só o status | 98% | 0,4% | 0,3% |
| Só o `ActivitySpinner` | 0,1% | — | 0,1% |

Uma janela fora da tela pode desenhar mais quadros do que uma à vista. Os valores servem para comparar os casos, não para prever o consumo na tela.

## Limites

- Trechos à espera: 256 KiB ou 512 eventos por sessão. Depois disso, eles entram na sessão sem avisar a tela.
- Terminal: 2 MiB, 16 KiB por linha e 5.000 linhas. Saída de comando: 2.000 linhas.
- Gravação: 400 ms depois do último dado e, com dados contínuos, no máximo 5 s depois do primeiro. O estado da janela não muda isso.

## Testes

O relógio é injetado por `PaceScheduler`, e `VirtualPace` o avança nos testes. O estado da janela é injetado em `WindowActivityMonitor`. Com `uiTesting`, a janela conta sempre como em foco, e `simulate(_:)` troca o estado. Cobertura total, outro Space e reabertura pelo Dock são conferidos à mão, porque um teste não pode mostrar janelas.
