# Idioma da interface

Em **Configurações → Aplicativo**, a pessoa escolhe **Automático (idioma do sistema)**, **Português (Brasil)** ou **English (United States)**. A troca vale na hora, sem reiniciar, em todas as janelas.

## Comportamento

- **Automático** usa o primeiro idioma da lista do macOS que o app conhece: qualquer português leva a Português (Brasil), qualquer inglês leva a English (United States). Sem nenhum dos dois, vale o inglês. O app relê a lista ao abrir, quando o macOS avisa da mudança e quando volta ao primeiro plano.
- A escolha manual resiste a mudanças do sistema. Uma preferência ausente ou inválida vira Automático sem afetar as outras.
- Só as palavras mudam. Região, fuso, calendário, ordem da data, separadores e relógio de 12 ou 24 horas continuam os do macOS. Um separador numérico escolhido à mão no macOS pode não valer quando o idioma do app é diferente do idioma do sistema.
- Tokens abreviados e tempo relativo seguem a região do Mac também em português: com região dos Estados Unidos, "35.5 mil". O texto salvo continua no formato brasileiro.
- Uma entrada malformada na lista do macOS, como `pt-!`, é ignorada.
- Trocar o idioma não inicia turno, não consulta conectores e não recria telas: rascunho, foco, seleção e rolagem ficam.
- **Não muda com o idioma:** o que vai aos agentes, o que é gravado em cards e serviços, títulos digitados, conteúdo de mensagens, dados de serviços, ditado e leitura em voz alta.
- Nomes que vêm de fora ficam literais mesmo quando coincidem com um nome do app, como um chat chamado "Reunião" ou uma imagem "Página inicial.png". Itens salvos antes desta versão aparecem como foram gravados.
- A conta principal com o nome de fábrica aparece como "Main" em inglês. Se outra conta do agente já se chama assim, mesmo removida, ela aparece como "Main (CLI default)". Os nomes digitados não mudam.
- Avisos do app na conversa acompanham o idioma. Avisos salvos antes desta versão ficam como foram gravados.

## Onde fica cada parte

| Parte | Lugar |
| --- | --- |
| Escolha e regra de resolução | `InterfaceLanguage` e `EffectiveLanguage`, em `Application` |
| Idioma em uso e `Locale` de exibição | `InterfaceLocalizer`, em `App/Localization/` |
| Textos | `App/Resources/Localizable.xcstrings` (fonte `pt-BR`, tradução `en`) |
| Permissões de microfone e fala | `App/Resources/InfoPlist.xcstrings` (o macOS usa o idioma do sistema) |
| Texto de tela, resolvido só ao desenhar | `UIText`, no app |
| Texto que nasce no pacote | `AppText`, em `Domain`: chave, parâmetros e o texto em português |
| Nomes fixos dos conectores | `ContentTexts.swift`, no app |

O texto em português de `AppText` é o que fica salvo e o que vai ao agente. A chave só serve para mostrar na tela.

## Como acrescentar um texto

1. Crie a chave em `Localizable.xcstrings` com os dois idiomas e `extractionState` igual a `manual`. Parâmetros têm posição e nome: `%1$(name)@` para texto e `%1$(count)lld` para contagem.
2. Em plural, a contagem é o parâmetro 1. O português precisa das formas `zero`, `one` e `other`: sem `zero`, 0 sairia no singular. Número que não é contagem (issue, porta, código) vai como texto, porque `%lld` agrupa os milhares.
3. No app, use `UIText(.minhaChave)`. O Xcode gera o símbolo, e chave ausente não compila. Dado de fora entra como `.verbatim`.
4. No pacote, use `AppText("minha.chave", "Texto em português", parâmetros)`, com o mesmo texto do catálogo.
   - Se o texto dá nome a algo que também pode vir de fora, marque a origem na criação, com o `init` que recebe `AppText` ou `Attachment.named(_:)`. Não reconheça o nome pelo texto.
5. Fora do SwiftUI (AppKit, menus, notificações), resolva com `model.text(_:)` ao mostrar.

## Cuidados

- Folhas e popovers do SwiftUI voltam ao idioma do sistema. Use `interfaceSheet` e `interfacePopover`.
- Não interpole `UIText` numa string: componha com `UIText { text in .chave(x: text(outro)) }` ou `UIText.joined`.
- `==` de `AppText` e `UIText` compara só o português. Para saber se algo muda na tela, use `isShownLike(_:)`, como faz `Text(_: UIText)`.
- Se os parâmetros não combinam com o catálogo, em quantidade ou tipo, a tela mostra o texto fonte.
- Não guarde texto resolvido em `SessionProjection`, no estado salvo nem em cache sem o idioma na chave.
- Não use `String(localized:)` direto. Com um idioma diferente do idioma do processo, ele relê o catálogo do disco a cada chamada. `InterfaceCatalog` consulta o pacote de cada idioma já carregado.

- Nos testes, `UIText` e `AppText` aceitam literais em português (`Text+Literal.swift`). O código do app não aceita, então o esquema `MyWorkstationTests` pode passar com um erro que só aparece no alvo do app. Compile também o esquema `MyWorkstation`, como faz `scripts/test.sh`.

## Verificação

`scripts/check-translations.py` roda em `scripts/test.sh` e falha com chave ausente ou sem uso, texto vazio ou pendente, parâmetros diferentes entre os idiomas, `AppText` com quantidade errada de parâmetros, plural incompleto, português do código diferente do catálogo, literal novo na tela e folha ou popover sem o idioma. Se um literal não for texto de interface, marque a linha com `// sem-traducao:` e o motivo.
