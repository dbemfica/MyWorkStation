/// Divide um texto puro longo entre parágrafos, para uma resposta que cresce só mudar o último pedaço.
/// Um texto menor que `limit` fica inteiro.
public enum PlainTextPieces {
    /// Tamanho, em bytes, a partir do qual um pedaço termina no próximo fim de parágrafo.
    public static let limit = 16_000

    /// Os pedaços juntos, com uma quebra de linha entre eles, são o texto original.
    public static func split(_ text: String, limit: Int = limit) -> [String] {
        guard limit > 2, text.utf8.count > limit else { return [text] }
        var text = text
        return text.withUTF8 { bytes in
            let newline = UInt8(ascii: "\n")
            var pieces: [String] = []
            var start = 0, index = limit
            while index < bytes.count {
                // Fim de parágrafo com uma linha vazia só e texto depois. Um `Text` terminado em duas linhas vazias tem
                // altura diferente da que elas ocupam no meio dele.
                guard bytes[index] != newline, index - start > limit, bytes[index - 1] == newline, bytes[index - 2] == newline,
                      bytes[index - 3] != newline else {
                    index += 1
                    continue
                }
                pieces.append(String(decoding: bytes[start..<(index - 1)], as: UTF8.self))
                start = index
                index += limit
            }
            pieces.append(String(decoding: bytes[start...], as: UTF8.self))
            return pieces
        }
    }
}
