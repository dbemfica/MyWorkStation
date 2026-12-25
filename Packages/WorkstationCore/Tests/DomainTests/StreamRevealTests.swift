import Foundation
import Testing
import Domain

/// O que a resposta em andamento mostra: blocos Markdown prontos, em intervalos, sem relógio dentro.
@Suite("Entrega da resposta em blocos")
struct StreamRevealTests {
    private func ms(_ value: Int) -> Duration { .milliseconds(value) }

    /// O que aparece logo depois de o texto chegar inteiro a uma mensagem que ainda não mostrava nada.
    private func first(_ text: String) -> String {
        var reveal = StreamReveal()
        reveal.update(text, now: .zero)
        return reveal.displayed
    }

    @Test("linha em branco fora de cerca libera o parágrafo")
    func blankLine() {
        #expect(first("Um parágrafo") == "")
        #expect(first("Um parágrafo\n") == "")
        #expect(first("Um parágrafo\n\nOutro") == "Um parágrafo\n\n")
        #expect(first("Um\n\nDois\n\nTr") == "Um\n\nDois\n\n")
        #expect(first("\n\n") == "", "só espaço não é bloco")
    }

    @Test("item novo libera o anterior, mesmo com a linha ainda incompleta")
    func listItems() {
        #expect(first("- um") == "")
        #expect(first("- um\n- d") == "- um\n")
        #expect(first("- um\n- dois\n") == "- um\n")
        #expect(first("1. um\n2. d") == "1. um\n")
        #expect(first("Antes:\n- um") == "Antes:\n")
        #expect(first("- um\n- ") == "", "o marcador sozinho ainda não é um item")
    }

    @Test("cerca fechada libera o código; cerca aberta não tem ponto de corte")
    func fences() {
        #expect(first("```swift\nlet a = 1\n\n- não é item\n# nem título\n") == "")
        #expect(first("```swift\nlet a = 1\n```\n") == "```swift\nlet a = 1\n```\n")
        #expect(first("```\na\n```") == "", "o fecho ainda pode continuar")
        #expect(first("~~~\na\n\n```\n\nb\n") == "", "o fecho usa o mesmo caractere")
        #expect(first("````\na\n```\n\nb\n") == "", "o fecho tem pelo menos o mesmo tamanho")
        #expect(first("```\na\n``` swift\n\nb\n") == "", "o fecho não tem linguagem")
        #expect(first("~~~\na\n~~~~\n") == "~~~\na\n~~~~\n")
        #expect(first("Texto\n\n```\nx\n\ny") == "Texto\n\n")
    }

    @Test("cerca aberta na linha de um item de lista")
    func fenceOnListItem() {
        #expect(first("- ```sh\n  ls\n\n  pwd\n") == "")
        #expect(first("- ```sh\n  ls\n  ```\n") == "- ```sh\n  ls\n  ```\n")
        #expect(first("1. - ~~~\n     a\n\n") == "")
        // A linha menos recuada encerra o item e a cerca.
        #expect(first("- ```\n  a\nfora\n\nmais") == "- ```\n  a\nfora\n\n")
    }

    @Test("título sem recuo encerra o bloco anterior")
    func headingBoundary() {
        #expect(first("Texto\n## Título\n") == "Texto\n")
        #expect(first("Texto\n  ## Recuado\n") == "")
        #expect(first("Texto\n#hashtag\n") == "")
    }

    @Test("título ou linha só em negrito esperam o conteúdo")
    func titlesWaitForContent() {
        #expect(first("## Título\n\n") == "")
        #expect(first("**Resumo:**\n\n") == "")
        #expect(first("## Título\n\n- um") == "")
        #expect(first("Antes\n\n## Título\n\n") == "Antes\n\n")
        #expect(first("## Título\n\nConteúdo\n\nFim") == "## Título\n\nConteúdo\n\n")
        #expect(first("**um** e **dois**.\n\nx") == "**um** e **dois**.\n\n")
    }

    @Test("no máximo uma entrega a cada 400 ms, e o que ficou pronto aparece no fim da janela")
    func interval() {
        var reveal = StreamReveal()
        reveal.update("Um\n\n", now: .zero)
        #expect(reveal.displayed == "Um\n\n")
        #expect(reveal.deadline == nil)
        reveal.update("Um\n\nDois\n\n", now: ms(100))
        #expect(reveal.displayed == "Um\n\n")
        #expect(reveal.deadline == ms(400))
        reveal.update("Um\n\nDois\n\n", now: ms(399))
        #expect(reveal.displayed == "Um\n\n")
        reveal.update("Um\n\nDois\n\n", now: ms(400))
        #expect(reveal.displayed == "Um\n\nDois\n\n")
        #expect(reveal.deadline == nil)
    }

    @Test("800 ms sem texto novo mostram tudo, e cada trecho novo reinicia a espera")
    func idle() {
        var reveal = StreamReveal()
        reveal.update("Um", now: .zero)
        #expect(reveal.deadline == ms(800))
        reveal.update("Um dois", now: ms(500))
        #expect(reveal.deadline == ms(1300))
        reveal.update("Um dois", now: ms(1000))
        #expect(reveal.deadline == ms(1300), "repetir o mesmo texto não reinicia")
        reveal.update("Um dois", now: ms(1299))
        #expect(reveal.displayed == "")
        reveal.update("Um dois", now: ms(1300))
        #expect(reveal.displayed == "Um dois")
        #expect(reveal.deadline == nil)
    }

    @Test("o que já apareceu não encolhe")
    func neverShrinks() {
        var reveal = StreamReveal()
        reveal.update("Um\n\nDois", now: .zero)
        reveal.update("Um\n\nDois", now: ms(800))
        #expect(reveal.displayed == "Um\n\nDois")
        reveal.update("Um\n\nDois três", now: ms(1300))
        #expect(reveal.displayed == "Um\n\nDois")
        reveal.update("Um\n\nDois três\n\nQ", now: ms(1800))
        #expect(reveal.displayed == "Um\n\nDois três\n\n")
    }

    @Test("texto reescrito pelo provedor substitui o mostrado")
    func rewrite() {
        var reveal = StreamReveal()
        reveal.update("Um\n\nDois", now: .zero)
        reveal.update("Outro\n\ntexto", now: ms(10))
        #expect(reveal.displayed == "Outro\n\ntexto")
        reveal.update("Outro\n\ntexto novo\n\nfim", now: ms(1000))
        #expect(reveal.displayed == "Outro\n\ntexto novo\n\n")
    }

    @Test("fim de linha do Windows")
    func crlf() {
        #expect(first("Um\r\n\r\nDois") == "Um\r\n\r\n")
        #expect(first("```\r\na\r\n```\r\n") == "```\r\na\r\n```\r\n")
        #expect(first("- um\r\n- d") == "- um\r\n")
        #expect(first("Um\r\n\r") == "", "o \\r final pode ser metade de um \\r\\n")
    }

    static let sample = """
    ## Plano

    Primeiro parágrafo com **negrito**.
    Segunda linha.

    - um
    - dois
      continuação

    ```swift
    let a = 1

    // - não é item
    ```
    **Fim:**

    1. passo
    2. outro
    # Último
    texto final
    """

    @Test("qualquer divisão dos trechos termina igual, sem voltar atrás nem reler linhas",
          arguments: [1, 2, 3, 5, 8, 13, 64, 1_000], ["\n", "\r\n"])
    func anyChunking(size: Int, newline: String) {
        let text = Self.sample.replacingOccurrences(of: "\n", with: newline)
        let scalars = Array(text.unicodeScalars)
        var reveal = StreamReveal()
        var time = Duration.zero
        var received = String.UnicodeScalarView()
        var previous = ""
        for start in stride(from: 0, to: scalars.count, by: size) {
            received.append(contentsOf: scalars[start..<min(start + size, scalars.count)])
            reveal.update(String(received), now: time)
            #expect(reveal.displayed.utf8.starts(with: previous.utf8), "voltou atrás com \(size)")
            #expect(text.utf8.starts(with: reveal.displayed.utf8))
            previous = reveal.displayed
            time += ms(400)
        }
        #expect(reveal.scannedLines == Self.sample.split(separator: "\n", omittingEmptySubsequences: false).count - 1)
        #expect(reveal.displayed.hasSuffix("# Último" + newline) == false)
        #expect(reveal.displayed.hasSuffix("2. outro" + newline))
        reveal.update(String(received), now: time + ms(800))
        #expect(reveal.displayed == text)
    }
}
