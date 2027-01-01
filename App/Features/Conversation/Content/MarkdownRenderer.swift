import SwiftUI
import Domain
import Application

/// Renderiza markdown em blocos nativos de SwiftUI. A formatação inline
/// (negrito, itálico, código, links) fica por conta do `AttributedString`.
struct MarkdownRenderer: ContentRenderer {
    let format = ContentFormatID.markdown
    var highlighter = SyntaxHighlighter.shared

    func body(for text: String) -> AnyView {
        AnyView(MarkdownView(blocks: MarkdownParser.parse(text)))
    }

    nonisolated func prepare(_ text: String) -> any Sendable {
        let blocks = MarkdownParser.parse(text)
        highlighter.warm(blocks)
        return blocks
    }

    /// Lê só o que pode ter mudado e prepara as cores só dos blocos novos.
    nonisolated func prepare(_ text: String, after previous: PreparedContent) -> PreparedValue {
        let last = previous.progress as? MarkdownDocument
        let document = last?.updated(text) ?? MarkdownDocument(text)
        // O primeiro desenho de um texto longo sai sem as cores: só uma leitura continuada já as preparou.
        let known = last?.blocks ?? []
        let kept = zip(document.blocks, known).prefix { $0 == $1 }.count
        highlighter.warm(Array(document.blocks[kept...]))
        return PreparedValue(value: document.blocks, progress: document)
    }

    /// Sem as cores: `MarkdownCodeBlock` as pede quando aparece.
    nonisolated func prepareFirstDisplay(_ text: String) -> any Sendable { MarkdownParser.parse(text) }

    func body(for content: PreparedContent) -> AnyView {
        guard let blocks = content.value as? [MarkdownBlock] else { return body(for: content.text) }
        return AnyView(MarkdownView(blocks: blocks))
    }
}

struct MarkdownView: View {
    let blocks: [MarkdownBlock]

    var body: some View {
        VStack(alignment: .leading, spacing: Size.conversationGap) {
            ForEach(MarkdownChunk.chunks(of: blocks)) { chunk in
                RestingChunk(content: chunk, canRest: chunk.canRest) { MarkdownBlocks(blocks: $0.blocks, start: $0.id) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }
}

/// Blocos seguidos de uma resposta; `start` é a posição do primeiro nela.
struct MarkdownBlocks: View {
    let blocks: [MarkdownBlock]
    let start: Int

    var body: some View {
        VStack(alignment: .leading, spacing: Size.conversationGap) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { offset, block in
                let index = start + offset
                MarkdownBlockView(block: block)
                    // Completa os 24 pt entre seções; o primeiro título fica no alto da resposta.
                    .padding(.top, index > 0 && block.isHeading ? Size.conversationSectionGap - Size.conversationGap : 0)
                    .modifier(BlockFadeIn(index: index))
            }
        }
    }
}

private extension MarkdownBlock {
    var isHeading: Bool { if case .heading = self { true } else { false } }
}

private struct AllowsLocalMarkdownLinksKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Só mensagens da conversa convertem caminhos locais em links clicáveis; Markdown remoto nunca aponta para o disco.
    var allowsLocalMarkdownLinks: Bool {
        get { self[AllowsLocalMarkdownLinksKey.self] }
        set { self[AllowsLocalMarkdownLinksKey.self] = newValue }
    }
}

enum MarkdownInline {
    /// Distância entre o código e o texto ao lado, ocupada pelo fundo do trecho.
    static let codeMargin: CGFloat = 5

    /// Cores do código, do destaque e dos links. O texto não muda, então seleção e cópia continuam iguais.
    static func styled(_ text: AttributedString, codeSize: CGFloat, resolveLocalLinks: Bool = false) -> AttributedString {
        var styled = text
        for run in text.runs {
            let intent = run.inlinePresentationIntent ?? []
            if intent.contains(.stronglyEmphasized) { styled[run.range].swiftUI.foregroundColor = Palette.textEmphasis }
            if intent.contains(.code) {
                styled[run.range].swiftUI.font = .system(size: codeSize, design: .monospaced)
                styled[run.range].swiftUI.foregroundColor = Palette.codeText
                // Espaço para o fundo arredondado, sem inserir caracteres no texto.
                styled[styled.characters.index(before: run.range.upperBound)..<run.range.upperBound].swiftUI.kern = codeMargin
                if run.range.lowerBound > text.startIndex {
                    styled[styled.characters.index(before: run.range.lowerBound)..<run.range.lowerBound].swiftUI.kern = codeMargin
                }
            }
            if let link = run.link {
                if resolveLocalLinks {
                    let normalized = ConversationLink.clickableURL(for: link)
                    if normalized != link { styled[run.range].link = normalized }
                }
                styled[run.range].swiftUI.foregroundColor = Palette.link
                styled[run.range].swiftUI.underlineStyle = .single
            }
        }
        return styled
    }

    /// Interpreta só a marcação inline, preservando quebras de linha e espaços.
    static func attributed(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: false,
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}

/// Texto com formatação inline; imagens `![alt](https://…)` aparecem como imagens entre os trechos de texto.
/// Marca os trechos de código para `InlineCodeRenderer`.
private struct InlineCodeMark: TextAttribute {}

/// Desenha o fundo arredondado atrás do código, sem acrescentar caracteres nem mudar a linha de base.
private struct InlineCodeRenderer: TextRenderer {
    var displayPadding: EdgeInsets { EdgeInsets(top: 2, leading: MarkdownInline.codeMargin, bottom: 2, trailing: MarkdownInline.codeMargin) }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            var box: CGRect?
            for run in line {
                if run[InlineCodeMark.self] != nil {
                    let bounds = run.typographicBounds
                    let rect = CGRect(x: bounds.origin.x, y: bounds.origin.y - bounds.ascent, width: bounds.width - MarkdownInline.codeMargin,
                                      height: bounds.ascent + bounds.descent)
                    box = box?.union(rect) ?? rect
                } else {
                    fill(&box, in: &context)
                }
            }
            fill(&box, in: &context)
        }
        for line in layout { context.draw(line) }
    }

    private func fill(_ box: inout CGRect?, in context: inout GraphicsContext) {
        guard let rect = box else { return }
        box = nil
        let shape = Path(roundedRect: rect.insetBy(dx: 1 - MarkdownInline.codeMargin, dy: -2), cornerRadius: Size.radiusInlineCode)
        context.fill(shape, with: .color(Palette.codeBackground))
        context.stroke(shape, with: .color(.white.opacity(0.1)), lineWidth: Size.borderWidth)
    }
}

private struct MarkdownInlineView: View {
    let text: String
    var style = Typo.answer
    @Environment(\.fontPreferences) private var preferences
    @Environment(\.allowsLocalMarkdownLinks) private var allowsLocalLinks

    private func styled(_ text: AttributedString) -> AttributedString {
        MarkdownInline.styled(text, codeSize: preferences.pointSize(base: style.size) - 2, resolveLocalLinks: allowsLocalLinks)
    }

    @ViewBuilder private func content(_ text: AttributedString) -> some View {
        let styled = styled(text)
        if styled.runs.contains(where: { $0.inlinePresentationIntent?.contains(.code) == true }) {
            styled.runs[\.inlinePresentationIntent].reduce(Text(verbatim: "")) { result, run in
                let piece = Text(AttributedString(styled[run.1]))
                return run.0?.contains(.code) == true ? Text("\(result)\(piece.customAttribute(InlineCodeMark()))") : Text("\(result)\(piece)")
            }
            .textRenderer(InlineCodeRenderer())
            .fixedSize(horizontal: false, vertical: true)
        } else {
            Text(styled).fixedSize(horizontal: false, vertical: true)
        }
    }

    var body: some View {
        if text.contains("![") {
            let parts = MessageMarkdown.parts(of: text)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(parts.indices, id: \.self) { index in
                    switch parts[index] {
                    case let .text(text):
                        content(text)
                    case let .image(url, alternative):
                        MarkdownImageView(url: url, alternative: alternative)
                    }
                }
            }
        } else {
            content(MarkdownInline.attributed(text))
        }
    }
}

private struct MarkdownBlockView: View {
    let block: MarkdownBlock

    var body: some View {
        let _ = BodyCounter.hitContentPiece()
        switch block {
        case let .heading(level, text):
            MarkdownInlineView(text: text, style: Self.headingStyle(level))
                .type(Self.headingStyle(level))
                .foregroundStyle(Palette.textEmphasis)
                .accessibilityAddTraits(.isHeader)
        case let .paragraph(text):
            MarkdownInlineView(text: text)
                .type(Typo.answer)
        case let .codeBlock(language, code):
            MarkdownCodeBlock(language: language, code: code)
        case let .list(ordered, start, items):
            MarkdownList(ordered: ordered, start: start, items: items)
        case let .quote(blocks):
            HStack(alignment: .top, spacing: Size.space3) {
                RoundedRectangle(cornerRadius: 1).fill(Palette.border).frame(width: 3)
                VStack(alignment: .leading, spacing: Size.space2) {
                    ForEach(Array(blocks.enumerated()), id: \.offset) { _, inner in
                        MarkdownBlockView(block: inner)
                    }
                }
                .foregroundStyle(Palette.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        case let .table(header, alignments, rows):
            MarkdownTable(header: header, alignments: alignments, rows: rows)
        case .thematicBreak:
            Rectangle().fill(Palette.separator).frame(height: 1).accessibilityHidden(true)
        }
    }

    private static func headingStyle(_ level: Int) -> WorkstationTokens.TypeStyle {
        switch level {
        case 1: Typo.markdownH1
        case 2: Typo.markdownH2
        default: Typo.markdownH3
        }
    }
}

private struct MarkdownCodeBlock: View {
    @Environment(AppModel.self) private var model
    let language: String?
    let code: String

    /// Cores que chegaram depois do primeiro desenho; ficam aqui mesmo que saiam do cache.
    @State private var late: (request: Request, text: AttributedString)?

    private struct Request: Equatable {
        let language: String?, code: String
        /// As cores já estavam no cache ao desenhar.
        var isReady = false
    }

    /// O desenho só consulta as cores prontas. Sem elas, ou sem suporte à linguagem, mostra o texto puro, com a mesma
    /// fonte e altura.
    private func shown(_ ready: AttributedString?) -> Text {
        if let ready { return Text(ready) }
        if let late, late.request == Request(language: language, code: code) { return Text(late.text) }
        return Text(verbatim: code.isEmpty ? " " : code)
    }

    var body: some View {
        let ready = SyntaxHighlighter.shared.cached(code, language: language)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Size.space2) {
                Text(language.map(UIText.verbatim) ?? UIText(.conversationCode)).type(Typo.caption).foregroundStyle(Palette.textSecondary)
                Spacer(minLength: 0)
                IconButton(symbol: "document.on.document", label: UIText(.conversationCopyCode), size: 24) {
                    model.showToast(model.conversationActions.copyCode(code))
                }
            }
            .padding(.leading, Size.space3)
            .padding(.trailing, Size.space1)
            .padding(.top, Size.space1)
            ScrollView(.horizontal) {
                shown(ready)
                    .type(Typo.codeBlock, monospaced: true)
                    .foregroundStyle(Palette.text)
                    .fixedSize()
                    .padding(.horizontal, Size.space3)
                    .padding(.bottom, Size.space3)
                    .padding(.top, Size.space1)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(radius: Size.radiusCodeBlock)
        .task(id: Request(language: language, code: code, isReady: ready != nil)) {
            guard ready == nil, let text = await SyntaxHighlighter.shared.colored(code, language: language), !Task.isCancelled else { return }
            late = (Request(language: language, code: code), text)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(language.map { UIText(.conversationCodeBlockIn(value: $0)) } ?? UIText(.conversationCodeBlock))
    }
}

private struct MarkdownList: View {
    let ordered: Bool
    let start: Int
    let items: [MarkdownListItem]

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space1) {
            ForEach(Array(items.enumerated()), id: \.offset) { offset, item in
                HStack(alignment: .firstTextBaseline, spacing: Size.space2) {
                    marker(for: item, number: start + offset)
                        .foregroundStyle(Palette.textSecondary)
                        .frame(minWidth: 16, alignment: .trailing)
                    VStack(alignment: .leading, spacing: Size.space1) {
                        if !item.text.isEmpty {
                            MarkdownInlineView(text: item.text)
                                .type(Typo.answer)
                        }
                        ForEach(Array(item.children.enumerated()), id: \.offset) { _, child in
                            MarkdownBlockView(block: child)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func marker(for item: MarkdownListItem, number: Int) -> some View {
        switch item.task {
        case .done:
            Image(systemName: "checkmark.square.fill").foregroundStyle(Palette.success)
                .accessibilityLabel(UIText(.activityStateCompleted))
        case .open:
            Image(systemName: "square").accessibilityLabel(UIText(.conversationPending))
        case nil:
            Text(ordered ? "\(number)." : "•").type(Typo.answer).monospacedDigit()
        }
    }
}

private struct MarkdownTable: View {
    let header: [String]
    let alignments: [MarkdownTableAlignment]
    let rows: [[String]]

    var body: some View {
        ScrollView(.horizontal) {
            Grid(alignment: .leading, horizontalSpacing: Size.space4, verticalSpacing: Size.space2) {
                GridRow {
                    ForEach(Array(header.enumerated()), id: \.offset) { column, text in
                        cell(text, column: column, bold: true)
                    }
                }
                Rectangle().fill(Palette.separator).frame(height: 1).gridCellColumns(max(header.count, 1))
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { column, text in
                            cell(text, column: column, bold: false)
                        }
                    }
                }
            }
            .padding(Size.space3)
        }
        .scrollBounceBehavior(.basedOnSize)
        .surface(radius: Size.radiusCodeBlock)
    }

    private func cell(_ text: String, column: Int, bold: Bool) -> some View {
        let alignment = alignments.indices.contains(column) ? alignments[column] : .leading
        return MarkdownInlineView(text: text, style: Typo.activity)
            .type(Typo.activity)
            .fontWeight(bold ? .semibold : .regular)
            .foregroundStyle(bold ? Palette.textEmphasis : Palette.text)
            .gridColumnAlignment(Self.horizontal(alignment))
            .frame(maxWidth: .infinity, alignment: Self.frame(alignment))
    }

    private static func horizontal(_ alignment: MarkdownTableAlignment) -> HorizontalAlignment {
        switch alignment {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }

    private static func frame(_ alignment: MarkdownTableAlignment) -> Alignment {
        switch alignment {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }
}
