import CoreGraphics

/// Onde começa o trecho final da conversa, montado junto numa linha só. A pilha preguiçosa estima a altura do que não
/// montou e, perto do fim, descartava uma linha mais alta que a janela quando havia outra abaixo. Com o trecho numa linha
/// só, ela é a única à vista enquanto a conversa acompanha o fim.
@MainActor
final class ThreadTail {
    /// Mais alto que qualquer janela.
    static let minimumHeight: CGFloat = 2000
    /// Menor altura de uma linha, com o espaço até a seguinte.
    static let minimumRowHeight: CGFloat = 50
    /// Linhas montadas antes de escolher outro começo. Cada troca remonta as linhas que saem do trecho.
    static let rowLimit = 80

    private var first: String?

    /// Posição da primeira linha do trecho. `texts` são os textos desenhados numa linha.
    func start(of rows: [String], following: Bool, texts: (String) -> [String]) -> Int {
        // Quem lê mais acima pode estar na linha que trocaria de lugar.
        if let first, let index = rows.lastIndex(of: first), !following || rows.count - index <= Self.rowLimit { return index }
        var index = rows.count, height: CGFloat = 0
        while index > 0, height < Self.minimumHeight {
            index -= 1
            height += max(Self.minimumRowHeight, texts(rows[index]).map(Self.minimumHeight).reduce(0, +))
        }
        first = index < rows.count ? rows[index] : nil
        return index
    }

    /// Estimativa por baixo, com linhas de 20 pontos: a coluna cheia leva menos de 200 bytes, e cada parágrafo ocupa ao
    /// menos uma linha.
    private static func minimumHeight(_ text: String) -> CGFloat {
        var bytes = 0, paragraphs = 0, last: UInt8 = 0
        for byte in text.utf8 {
            bytes += 1
            if byte == 10, last == 10 { paragraphs += 1 }
            last = byte
        }
        return CGFloat(max(bytes / 200, paragraphs)) * 20
    }
}
