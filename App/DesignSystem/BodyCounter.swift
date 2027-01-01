/// Conta quantas vezes o corpo das telas principais é refeito. Só conta quando um teste liga; em Release não faz nada.
@MainActor
enum BodyCounter {
    #if DEBUG
    /// `nil` com a contagem desligada, que é o normal.
    static var counts: [String: Int]?
    /// Blocos e pedaços de texto de uma resposta, à parte das telas; `nil` com a contagem desligada.
    static var contentPieces: Int?
    #endif

    static func hit(_ view: StaticString) {
        #if DEBUG
        guard counts != nil else { return }
        counts?["\(view)", default: 0] += 1
        #endif
    }

    static func hitContentPiece() {
        #if DEBUG
        contentPieces? += 1
        #endif
    }
}
