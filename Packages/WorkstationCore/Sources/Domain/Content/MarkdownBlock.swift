/// Estrutura de blocos de um documento markdown. A formatação inline
/// (negrito, código, links) permanece no texto e é interpretada na apresentação.
public enum MarkdownBlock: Hashable, Sendable {
    case heading(level: Int, text: String)
    case paragraph(String)
    case codeBlock(language: String?, code: String)
    case list(ordered: Bool, start: Int, items: [MarkdownListItem])
    case quote([MarkdownBlock])
    case table(header: [String], alignments: [MarkdownTableAlignment], rows: [[String]])
    case thematicBreak
}

public struct MarkdownListItem: Hashable, Sendable {
    public enum Task: Hashable, Sendable { case open, done }

    public var text: String
    public var task: Task?
    /// Blocos aninhados no item, como sublistas e blocos de código.
    public var children: [MarkdownBlock]

    public init(text: String, task: Task? = nil, children: [MarkdownBlock] = []) {
        self.text = text
        self.task = task
        self.children = children
    }
}

public enum MarkdownTableAlignment: Hashable, Sendable { case leading, center, trailing }
