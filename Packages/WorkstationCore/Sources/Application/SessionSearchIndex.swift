import Foundation
import Domain

/// Textos já normalizados da busca, por sessão e por mensagem. Cada trecho é conferido com o original antes do uso,
/// então mudar uma mensagem refaz só ela, por qualquer caminho que a mudança tenha vindo.
struct SessionSearchIndex {
    private struct Piece {
        let source: String
        let normalized: String
        var cost: Int { source.utf8.count + normalized.utf8.count }

        /// Letras e números ASCII têm uma só forma em bytes: sem os bytes da palavra no texto, a comparação
        /// por caracteres, bem mais lenta, também não a acharia.
        func contains(_ word: String, isPlain: Bool) -> Bool {
            if isPlain, normalized.utf8.withContiguousStorageIfAvailable({ text in
                word.utf8.withContiguousStorageIfAvailable { memmem(text.baseAddress!, text.count, $0.baseAddress!, $0.count) == nil } ?? false
            }) ?? false { return false }
            return normalized.contains(word)
        }
    }

    /// Bytes guardados. Acima do limite, a sessão é normalizada a cada busca, sem ser guardada.
    private(set) var size = 0
    /// Textos normalizados desde o início; usado pelos testes.
    private(set) var normalizations = 0
    private let limit: Int
    private var documents: [SessionID: [Piece]] = [:]

    init(limit: Int = 32_000_000) { self.limit = limit }

    /// Todas as palavras aparecem no título, no projeto ou em alguma mensagem. As palavras não têm espaço,
    /// então procurar trecho a trecho equivale a procurar nos textos unidos por espaço.
    mutating func matches(_ session: AgentSession, words: [String]) -> Bool {
        let pieces = document(session)
        return words.allSatisfy { word in
            let isPlain = word.utf8.allSatisfy { (0x30...0x39).contains($0) || (0x61...0x7A).contains($0) }
            return pieces.contains { $0.contains(word, isPlain: isPlain) }
        }
    }

    private mutating func document(_ session: AgentSession) -> [Piece] {
        let old = documents[session.id] ?? []
        var pieces: [Piece] = []
        pieces.reserveCapacity(session.messages.count + 2)
        var changed = old.count != session.messages.count + 2
        func add(_ text: String) {
            let i = pieces.count
            if i < old.count, old[i].source == text { pieces.append(old[i]); return }
            changed = true
            normalizations += 1
            // O espaço mantém o começo do texto separado do anterior, como na regra sem índice.
            pieces.append(Piece(source: text, normalized: ModelSearch.normalize(" " + text)))
        }
        add(session.title)
        add(session.project)
        for message in session.messages { add(message.text) }
        guard changed else { return old }
        size -= old.reduce(0) { $0 + $1.cost }
        documents[session.id] = nil
        let cost = pieces.reduce(0) { $0 + $1.cost }
        if size + cost <= limit {
            documents[session.id] = pieces
            size += cost
        }
        return pieces
    }

    /// Solta as sessões que não existem mais.
    mutating func keep(_ ids: Set<SessionID>) {
        for id in documents.keys where !ids.contains(id) {
            size -= documents.removeValue(forKey: id)?.reduce(0) { $0 + $1.cost } ?? 0
        }
    }

    mutating func clear() {
        documents = [:]
        size = 0
    }
}
