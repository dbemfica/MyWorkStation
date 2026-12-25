import Foundation

public enum MessageMarkdown {
    public enum Part: Equatable, Sendable {
        case text(AttributedString)
        case image(url: URL, alternative: String)
    }

    public static func parts(of markdown: String) -> [Part] {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            appliesSourcePositionAttributes: true
        )
        guard let parsed = try? AttributedString(markdown: markdown, options: options) else {
            return [.text(AttributedString(markdown))]
        }

        var parts: [Part] = []
        var text = AttributedString()
        for run in parsed.runs {
            var content = AttributedString(parsed[run.range])
            content.markdownSourcePosition = nil
            guard let url = run.imageURL else {
                text.append(content)
                continue
            }

            let alternative = String(content.characters).replacingOccurrences(of: "\u{FFFC}", with: "")
            guard url.scheme?.lowercased() == "https", let host = url.host, !host.isEmpty,
                  url.user == nil, url.password == nil else {
                text.append(AttributedString(alternative))
                continue
            }

            if !text.characters.isEmpty {
                parts.append(.text(text))
                text = AttributedString()
            }
            parts.append(.image(url: url, alternative: alternative))
        }
        if !text.characters.isEmpty { parts.append(.text(text)) }
        return parts
    }
}
