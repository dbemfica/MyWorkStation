import SwiftUI
import AppKit
import Domain

/// Letra e altura de linha de uma saída monoespaçada.
struct OutputTextStyle: Equatable {
    var size: CGFloat
    /// `nil` usa a altura natural da fonte.
    var lineHeight: CGFloat?
}

/// Texto de saída selecionável e com rolagem própria. Recebe o texto inteiro, mas só escreve o que mudou.
struct OutputTextView: NSViewRepresentable {
    let text: String
    /// Total de linhas que já saíram do início do texto.
    var droppedLines = 0
    let style: OutputTextStyle
    let label: UIText
    var identifier = ""
    var inset: CGFloat = 0
    /// Com limite, a altura acompanha o conteúdo até ele. Sem limite, ocupa o espaço oferecido.
    var maxHeight: CGFloat?
    /// Vai ao fim a cada texto novo.
    var followsEnd = false

    func makeNSView(context: Context) -> OutputScrollView {
        let view = OutputScrollView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: OutputScrollView, context: Context) {
        view.output.setAccessibilityLabel(label.resolved(in: context.environment.locale))
        view.output.setAccessibilityIdentifier(identifier)
        view.output.textContainerInset = NSSize(width: inset, height: inset)
        view.followsEnd = followsEnd
        view.apply(style)
        view.show(text, droppedLines: droppedLines)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: OutputScrollView, context: Context) -> CGSize? {
        guard let maxHeight, let width = proposal.width, width.isFinite, width > 0 else { return nil }
        return CGSize(width: width, height: nsView.height(width: width, limit: maxHeight))
    }
}

final class OutputScrollView: NSScrollView {
    let output = NSTextView(usingTextLayoutManager: true)
    var followsEnd = false
    /// Contadores lidos pelos testes de desempenho.
    private(set) var writtenCharacters = 0
    private(set) var heightMeasurements = 0
    private var shown = ""
    private var shownDropped = 0
    private var style: OutputTextStyle?
    private var attributes: [NSAttributedString.Key: Any] = [:]
    private var measured: (sample: String, width: CGFloat, height: CGFloat)?
    /// O fim só pode ser alcançado depois que a view tem tamanho.
    private var startsAtEnd = true
    /// O gesto em curso pertence à conversa.
    private var gesturePasses = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        drawsBackground = false
        hasVerticalScroller = true
        autohidesScrollers = true
        borderType = .noBorder
        output.isEditable = false
        output.isSelectable = true
        output.isRichText = false
        output.drawsBackground = false
        output.isVerticallyResizable = true
        output.isHorizontallyResizable = false
        output.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        output.autoresizingMask = [.width]
        output.textContainerInset = .zero
        output.textContainer?.lineFragmentPadding = 0
        output.textContainer?.widthTracksTextView = true
        output.frame = NSRect(origin: .zero, size: contentSize)
        documentView = output
    }

    required init?(coder: NSCoder) { nil }

    // MARK: Texto

    func apply(_ style: OutputTextStyle) {
        guard style != self.style else { return }
        self.style = style
        measured = nil
        let font = NSFont.monospacedSystemFont(ofSize: style.size, weight: .regular)
        attributes = [.font: font, .foregroundColor: NSColor(Palette.text)]
        if let lineHeight = style.lineHeight {
            // Letras em cima e a folga embaixo, como no `Text`. Fixar a altura natural evita que um emoji aumente a linha.
            let natural = min(ceil(font.ascender - font.descender + font.leading), lineHeight)
            let paragraph = NSMutableParagraphStyle()
            paragraph.minimumLineHeight = natural
            paragraph.maximumLineHeight = natural
            paragraph.lineSpacing = lineHeight - natural
            attributes[.paragraphStyle] = paragraph
        }
        guard let storage = output.textStorage else { return }
        storage.setAttributes(attributes, range: NSRange(location: 0, length: storage.length))
    }

    func show(_ text: String, droppedLines: Int = 0) {
        let edit = OutputEdit(from: shown, to: text, droppedLines: droppedLines - shownDropped)
        shown = text
        shownDropped = droppedLines
        guard !edit.isEmpty, let storage = output.textStorage else { return }
        let selection = output.selectedRange()
        // Trocas separadas: agrupadas, o TextKit refaria o layout do primeiro ao último caractere.
        if edit.removedSuffix > 0 || !edit.inserted.isEmpty {
            storage.replaceCharacters(in: NSRange(location: storage.length - edit.removedSuffix, length: edit.removedSuffix),
                                      with: NSAttributedString(string: edit.inserted, attributes: attributes))
        }
        if edit.removedPrefix > 0 { storage.deleteCharacters(in: NSRange(location: 0, length: edit.removedPrefix)) }
        keep(selection, removedPrefix: edit.removedPrefix)
        writtenCharacters += edit.inserted.utf16.count
        goToEnd()
    }

    /// Mantém selecionado o mesmo trecho; o que saiu do texto sai da seleção.
    private func keep(_ selection: NSRange, removedPrefix: Int) {
        let length = output.textStorage?.length ?? 0
        let start = min(max(0, selection.location - removedPrefix), length)
        let end = min(max(0, NSMaxRange(selection) - removedPrefix), length)
        let kept = NSRange(location: start, length: end - start)
        if output.selectedRange() != kept { output.setSelectedRange(kept) }
    }

    override func layout() {
        super.layout()
        if startsAtEnd, !shown.isEmpty { goToEnd() }
    }

    /// Sem tamanho, fica para o primeiro layout que tiver. Com tamanho, vai na hora: o texto novo pode não causar outro layout.
    private func goToEnd() {
        guard followsEnd, contentSize.height > 0, contentSize.width > 0 else { return }
        startsAtEnd = false
        // O TextKit estima a altura do que não está à vista e a corrige ao rolar, o que muda o fim. As voltas têm limite
        // porque a correção pode não se estabilizar.
        for _ in 0..<3 {
            output.scrollToEndOfDocument(nil)
            output.textLayoutManager?.textViewportLayoutController.layoutViewport()
            if abs(output.frame.maxY - contentView.bounds.maxY) <= 1 { return }
        }
    }

    // MARK: Altura

    /// Altura do conteúdo até o limite. Mede só o começo do texto, que basta para encher a área em qualquer largura
    /// de tela; o que chega depois não pede nova medida.
    func height(width: CGFloat, limit: CGFloat) -> CGFloat {
        let sample = String(shown.unicodeScalars.prefix(4000))
        if let measured, measured.width == width, measured.sample == sample { return min(measured.height, limit) }
        heightMeasurements += 1
        // A linha vazia depois da última quebra só é medida com algum caractere nela.
        let text = sample.isEmpty || sample.last?.isNewline == true ? sample + " " : sample
        let bounds = NSAttributedString(string: text, attributes: attributes)
            .boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin])
        // O TextKit não conta a folga abaixo da última linha.
        let height = ceil(bounds.height) + ((attributes[.paragraphStyle] as? NSParagraphStyle)?.lineSpacing ?? 0)
        measured = (sample, width, height)
        return min(height, limit)
    }

    // MARK: Rolagem

    /// A rolagem segue para a conversa quando não há para onde ir aqui.
    func passesOn(deltaY: CGFloat) -> Bool {
        let visible = contentView.bounds
        let end = output.frame.maxY
        if end <= visible.height + 1 { return true }
        return deltaY > 0 ? visible.minY <= 0 : deltaY < 0 && visible.maxY >= end - 1
    }

    /// No trackpad a escolha vale pelo gesto inteiro, inclusive o embalo; na roda do mouse, a cada passo.
    override func scrollWheel(with event: NSEvent) {
        if event.phase == .began || (event.phase.isEmpty && event.momentumPhase.isEmpty) {
            gesturePasses = passesOn(deltaY: event.scrollingDeltaY)
        }
        if gesturePasses { nextResponder?.scrollWheel(with: event) } else { super.scrollWheel(with: event) }
    }
}
