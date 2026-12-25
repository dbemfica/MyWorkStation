import Foundation
import Domain

/// Texto que acompanha a mensagem para o agente: referências anexadas e trechos citados.
public enum ContextRendering {
    /// Acrescenta ao texto as referências (exceto arquivos, que cada adaptador anexa do seu jeito) e as citações.
    public static func append(_ context: [ContextItem], to text: String) -> String {
        var text = text
        let references = context.filter { $0.kind != .file && $0.kind != .quote }
        if !references.isEmpty {
            text += "\n\nContexto anexado pelo usuário:\n" + references.map { item in
                "- \(item.title)" + (item.externalID.map { " (\($0))" } ?? "") + (item.scope.map { " — \($0)" } ?? "")
            }.joined(separator: "\n")
        }
        let quotes = context.filter { $0.kind == .quote }
        if !quotes.isEmpty {
            text += "\n\nTrechos citados pelo usuário:\n" + quotes.map { item in
                let quoted = (item.scope ?? "").components(separatedBy: "\n").map { "> " + $0 }.joined(separator: "\n")
                return quoted + (item.comment.map { "\nComentário: \($0)" } ?? "")
            }.joined(separator: "\n\n")
        }
        return text
    }
}
