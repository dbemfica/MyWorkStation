import Foundation

/// Bloco que o app grava no fim da descrição do card. Só o que está entre os marcadores pertence ao app.
public enum CardBlock {
    /// Como o serviço guarda a descrição.
    public enum Format: Hashable, Sendable {
        /// Markdown que preserva comentários HTML: os marcadores não aparecem.
        case markdown
        /// Markdown sem essa garantia.
        case visibleMarkdown
        case html
    }

    /// Falta um marcador, ou ele se repete: não dá para saber o que é do app e o que é da pessoa.
    public struct Damaged: Error, Hashable, Sendable { public init() {} }

    /// Sem acentos, para que o serviço não os troque por entidades.
    public static let opening = "My Workstation: abertura do refinamento"
    public static let closing = "My Workstation: fim do refinamento"

    /// Troca o bloco anterior ou acrescenta um ao fim. O resto do texto original não muda.
    public static func writing(_ content: String, into original: String, format: Format) throws(Damaged) -> String {
        let block = render(content, format)
        guard let range = try locate(in: original, format) else {
            guard !original.allSatisfy(\.isWhitespace) else { return block }
            return original + (format == .html ? "\n" : "\n\n") + block
        }
        return original.replacingCharacters(in: range, with: block)
    }

    /// Texto da pessoa, sem o bloco. Um bloco danificado fica: pode haver texto dela no meio.
    public static func removing(from text: String, format: Format) -> String {
        guard let range = try? locate(in: text, format) else { return text }
        let rest = text.replacingCharacters(in: range, with: "")
        return range.upperBound == text.endIndex ? String(rest.reversed().drop(while: \.isWhitespace).reversed()) : rest
    }

    /// O card já tem exatamente este conteúdo.
    public static func holds(_ content: String, in text: String, format: Format) -> Bool {
        guard let range = try? locate(in: text, format) else { return false }
        return comparable(String(text[range]), format) == comparable(render(content, format), format)
    }

    // MARK: Conteúdo

    static let planLimit = 1500

    /// Requisitos, decisões, critérios e resumo do plano, em Markdown.
    public static func content(specification: String, revision: Int, workspace: String?) -> String {
        let specification = Specification(specification)
        var parts = ["## Especificação refinada (revisão \(revision))"]
        for section in [SpecificationSection.functional, .nonFunctional, .decisions, .acceptance, .plan] {
            guard let text = specification.content(of: section), !text.isEmpty else { continue }
            parts.append("### \(section.title)\n\n" + (section == .plan ? summary(text) : text))
        }
        return withoutLocalPaths(parts.joined(separator: "\n\n"), workspace: workspace)
    }

    /// Começo do plano, sem blocos de código.
    private static func summary(_ plan: String) -> String {
        var fence: (marker: Character, length: Int)?
        var lines: [Substring] = []
        var size = 0
        for line in plan.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            if case let .fence(marker, length, info) = MarkdownLine.classify(line) {
                if let open = fence {
                    if marker == open.marker, length >= open.length, info.isEmpty { fence = nil }
                } else {
                    fence = (marker, length)
                }
                continue
            }
            guard fence == nil else { continue }
            size += line.count + 1
            guard size <= planLimit else {
                lines.append("\n…")
                break
            }
            lines.append(line)
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Caminhos do projeto ficam relativos; dos outros sobra só o nome do arquivo.
    public static func withoutLocalPaths(_ text: String, workspace: String?) -> String {
        var text = text
        if var workspace, workspace.hasPrefix("/"), workspace.count > 1 {
            if workspace.hasSuffix("/") { workspace.removeLast() }
            text = text.replacingOccurrences(of: workspace + "/", with: "")
            let bare = NSRegularExpression.escapedPattern(for: workspace) + #"(?![\w.\-])"#
            text = text.replacingOccurrences(of: bare, with: ".", options: .regularExpression)
        }
        let end = #"[^\s`'"<>()\[\]]"#
        let roots = "Users|home|private|var|tmp|opt|Volumes|etc|usr|Library|Applications|System|root|srv|mnt"
        let pattern = #"(?<![\w.:/~\-])(?:file://)?(?:/(?:\#(roots))(?:/\#(end)*)?|~/\#(end)*|[A-Za-z]:\\\#(end)*)(?![\w\-])"#
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return text }
        for match in expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let range = Range(match.range, in: text) else { continue }
            text.replaceSubrange(range, with: shortened(String(text[range])))
        }
        return text
    }

    private static func shortened(_ path: String) -> String {
        let trailing = String(path.reversed().prefix { ".,;:!?".contains($0) }.reversed())
        let parts = path.dropLast(trailing.count).replacing("file://", with: "").split { $0 == "/" || $0 == "\\" }
        // O nome da pasta pessoal é o da pessoa.
        let isHome = parts.count <= 2 && ["Users", "home"].contains(parts.first.map(String.init) ?? "")
        guard let name = parts.last, parts.count > 1, !isHome else { return "…" + trailing }
        return "…/" + name + trailing
    }

    /// Outros cards cujo título ou link aparece no texto. O número sozinho é só uma referência.
    public static func mentions(of others: [RefinementCardReference], in text: String) -> [RefinementCardReference] {
        others.filter { other in
            [other.title, other.link?.absoluteString ?? ""].contains { value in
                guard value.count >= 4 else { return false }
                let pattern = #"(?<!\w)"# + NSRegularExpression.escapedPattern(for: value) + #"(?!\w)"#
                return text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
            }
        }
    }

    // MARK: Marcadores

    private static func render(_ content: String, _ format: Format) -> String {
        let content = content.replacingOccurrences(of: opening, with: "").replacingOccurrences(of: closing, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return switch format {
        case .markdown: "<!-- \(opening) -->\n\n\(content)\n\n<!-- \(closing) -->"
        case .visibleMarkdown: "— \(opening) —\n\n\(content)\n\n— \(closing) —"
        case .html: "<p>\(opening)</p>\n\(MarkdownHTML.render(content))\n<p>\(closing)</p>"
        }
    }

    private static func locate(in text: String, _ format: Format) throws(Damaged) -> Range<String.Index>? {
        let counts = (text.ranges(of: opening).count, text.ranges(of: closing).count)
        if counts == (0, 0) { return nil }
        guard counts == (1, 1), let start = marker(opening, in: text, format), let end = marker(closing, in: text, format),
              start.upperBound <= end.lowerBound, format != .html || isBalanced(text[start.upperBound..<end.lowerBound]) else { throw Damaged() }
        return start.lowerBound..<end.upperBound
    }

    /// O marcador sozinho na linha ou no parágrafo, mesmo que o editor do serviço tenha mudado o que há em volta.
    private static func marker(_ name: String, in text: String, _ format: Format) -> Range<String.Index>? {
        let name = NSRegularExpression.escapedPattern(for: name)
        let inline = "(?:span|b|strong|em|i|u|font)"
        let pattern = format == .html
            ? #"<(p|div)\b[^>]*>(?:\s|&nbsp;|<\#(inline)\b[^>]*>)*\#(name)(?:\s|&nbsp;|<br\s*/?>|</\#(inline)>)*</\1>"#
            : #"(?m)^[ \t]*(?:<!--|[—–\-*_\\]*)[ \t]*\#(name)[ \t]*(?:-->|[—–\-*_\\]*)[ \t]*(?=\r?$)"#
        return text.range(of: pattern, options: [.regularExpression, .caseInsensitive])
    }

    /// Nenhum recipiente abre de um lado do bloco e fecha do outro.
    private static func isBalanced(_ html: Substring) -> Bool {
        ["div", "table", "ul", "ol", "section"].allSatisfy { tag in
            guard let expression = try? NSRegularExpression(pattern: "<(/?)\(tag)\\b", options: .caseInsensitive) else { return false }
            var depth = 0
            for match in expression.matches(in: String(html), range: NSRange(location: 0, length: html.utf16.count)) {
                depth += match.range(at: 1).length == 0 ? 1 : -1
                if depth < 0 { return false }
            }
            return depth == 0
        }
    }

    /// O serviço pode reescrever espaços e, no HTML, a marcação: compara só o texto.
    private static func comparable(_ block: String, _ format: Format) -> String {
        var text = block
        if format == .html {
            text = text.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
            for (entity, value) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&amp;", "&")] {
                text = text.replacingOccurrences(of: entity, with: value)
            }
        }
        return text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

/// Markdown em HTML simples: todo texto é escapado e só entram links da web.
enum MarkdownHTML {
    static func render(_ markdown: String) -> String { MarkdownParser.parse(markdown).map(block).joined(separator: "\n") }

    private static func block(_ block: MarkdownBlock) -> String {
        switch block {
        case .heading(let level, let text): return "<h\(level)>\(inline(text))</h\(level)>"
        case .paragraph(let text): return "<p>\(inline(text))</p>"
        case .codeBlock(_, let code): return "<pre><code>\(escape(code))</code></pre>"
        case .list(let ordered, let start, let items):
            let tag = ordered ? "ol" : "ul"
            let open = ordered && start != 1 ? "<ol start=\"\(start)\">" : "<\(tag)>"
            return open + items.map { item in
                let mark = switch item.task {
                case .open?: "☐ "
                case .done?: "☑ "
                case nil: ""
                }
                return "<li>\(mark)\(inline(item.text))\(item.children.map(self.block).joined())</li>"
            }.joined() + "</\(tag)>"
        case .quote(let blocks): return "<blockquote>\(blocks.map(self.block).joined())</blockquote>"
        case .table(let header, _, let rows):
            func row(_ cells: [String], _ tag: String) -> String { "<tr>" + cells.map { "<\(tag)>\(inline($0))</\(tag)>" }.joined() + "</tr>" }
            return "<table>" + row(header, "th") + rows.map { row($0, "td") }.joined() + "</table>"
        case .thematicBreak: return "<hr>"
        }
    }

    private static func inline(_ text: String) -> String {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard let parsed = try? AttributedString(markdown: text, options: options) else { return escape(text) }
        return parsed.runs.map { run in
            var html = escape(String(parsed[run.range].characters)).replacingOccurrences(of: "\n", with: "<br>")
            let intent = run.inlinePresentationIntent ?? []
            if intent.contains(.code) { html = "<code>\(html)</code>" }
            if intent.contains(.strikethrough) { html = "<s>\(html)</s>" }
            if intent.contains(.emphasized) { html = "<em>\(html)</em>" }
            if intent.contains(.stronglyEmphasized) { html = "<strong>\(html)</strong>" }
            if let link = run.link, ["http", "https"].contains(link.scheme?.lowercased()) { html = "<a href=\"\(escape(link.absoluteString))\">\(html)</a>" }
            return html
        }.joined()
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
}
