import SwiftUI
import AppKit

/// Editor de código do resultado, sem correção nem troca de aspas. A altura vem de fora: uma linha tem sempre `lineHeight`.
struct GitCodeEditor: NSViewRepresentable {
    static let lineHeight: CGFloat = 20
    let text: String
    let label: UIText
    /// Linguagem das cores, como em `SyntaxHighlighter.language(forPath:)`.
    let language: String
    /// Rola por conta própria, para o arquivo inteiro; sem isso, cresce dentro da lista de trechos.
    var scrolls = false
    let onChange: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onChange) }

    func makeNSView(context: Context) -> NSView {
        let view = Self.makeTextView()
        view.delegate = context.coordinator
        context.coordinator.view = view
        view.isHorizontallyResizable = true
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        view.textContainer?.widthTracksTextView = false
        view.textContainer?.size = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        guard scrolls else { return view }
        view.isVerticallyResizable = true
        view.autoresizingMask = [.width]
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.documentView = view
        return scroll
    }

    func updateNSView(_ container: NSView, context: Context) {
        context.coordinator.onChange = onChange
        guard let view = context.coordinator.view else { return }
        view.setAccessibilityLabel(label.resolved(in: context.environment.locale))
        context.coordinator.show(text, language: language)
    }

    fileprivate static var attributes: [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = lineHeight
        paragraph.maximumLineHeight = lineHeight
        // Na altura fixa o AppKit encosta o texto embaixo; o ajuste o alinha ao número da linha.
        return [.font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular), .foregroundColor: NSColor(Palette.text),
                .paragraphStyle: paragraph, .baselineOffset: 2.5]
    }

    static func makeTextView() -> NSTextView {
        let view = NSTextView(usingTextLayoutManager: false)
        configure(view)
        return view
    }

    static func configure(_ view: NSTextView) {
        view.isRichText = false
        view.allowsUndo = true
        view.drawsBackground = false
        view.insertionPointColor = NSColor(Palette.accent)
        view.typingAttributes = attributes
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = Size.space2
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isAutomaticLinkDetectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var onChange: (String) -> Void
        weak var view: NSTextView?
        init(_ onChange: @escaping (String) -> Void) { self.onChange = onChange }

        /// Cores em preparo ou já aplicadas ao texto atual.
        private(set) var coloring: Task<Void, Never>?
        private var language = ""
        private static let colors: [SyntaxHighlighter.Kind: NSColor] = {
            let kinds: [SyntaxHighlighter.Kind] = [.keyword, .string, .number, .comment, .type, .property]
            return Dictionary(uniqueKeysWithValues: kinds.compactMap { kind in kind.color.map { (kind, NSColor($0)) } })
        }()
        /// Acima deste tamanho, em bytes, as cores esperam uma pausa na digitação.
        private static let pausedSize = 20_000

        func show(_ text: String, language: String) {
            guard let view else { return }
            let changesText = view.string != text
            guard changesText || self.language != language else { return }
            self.language = language
            // Só troca quando o texto veio de fora, para não mexer no cursor de quem digita.
            if changesText {
                view.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: GitCodeEditor.attributes))
                view.typingAttributes = GitCodeEditor.attributes
                view.undoManager?.removeAllActions(withTarget: view)
            }
            recolor(waits: false)
        }

        func textDidChange(_ notification: Notification) {
            guard let view else { return }
            recolor(waits: view.string.utf8.count > Self.pausedSize)
            onChange(view.string)
        }

        /// Analisa o texto fora da thread principal e pinta só se ele ainda for o mesmo.
        /// As cores são atributos temporários do desenho: não entram no texto, no desfazer nem na composição de acentos.
        private func recolor(waits: Bool) {
            coloring?.cancel()
            guard let text = view?.string else { return }
            let language = language
            coloring = Task { [weak self] in
                if waits { try? await Task.sleep(for: .milliseconds(150)) }
                guard !Task.isCancelled else { return }
                let ranges = await Task.detached(priority: .userInitiated) { SyntaxHighlighter.ranges(text, language: language) }.value
                guard !Task.isCancelled, let self, let view = self.view, view.string == text, let layout = view.layoutManager else { return }
                layout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: NSRange(location: 0, length: text.utf16.count))
                for (range, kind) in ranges {
                    if let color = Self.colors[kind] { layout.addTemporaryAttribute(.foregroundColor, value: color, forCharacterRange: range) }
                }
            }
        }
    }
}
