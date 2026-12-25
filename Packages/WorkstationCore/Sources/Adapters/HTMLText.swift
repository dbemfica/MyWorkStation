import Foundation

/// Conversão simples do HTML devolvido pelos serviços em texto.
enum HTMLText {
    static func plain(_ content: String) -> String {
        var s = content.replacing(/<br\s*\/?>/.ignoresCase(), with: "\n").replacing(/<\/(p|div)>/.ignoresCase(), with: "\n")
        s = s.replacing(/<[^>]+>/, with: "")
        for (entity, char) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&amp;", "&")] {
            s = s.replacingOccurrences(of: entity, with: char)
        }
        return s.split(separator: "\n", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Há marcação ou entidade a converter, e não só sinais de menor e maior no texto.
    static func isMarkup(_ text: String) -> Bool {
        text.contains(/<\/?[a-zA-Z][^>]*>|&(#\d+|[a-zA-Z]+);/)
    }
}
