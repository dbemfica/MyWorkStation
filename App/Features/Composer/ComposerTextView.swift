import SwiftUI
import AppKit
import Domain
import Application

/// O que foi colado no compositor ou arrastado para a conversa e não é texto comum.
enum ComposerPaste {
    case files([URL])
    case image(Data)
    case largeText(String)
}

/// Editor multilinha baseado em `NSTextView`: preserva seleção, undo e composição por IME.
/// Enter (ou ⌘ + Enter) envia; Shift + Enter insere quebra de linha.
struct ComposerTextView: NSViewRepresentable {
    @Binding var text: String
    @Binding var height: CGFloat
    var placeholder: String
    var canSend: () -> Bool
    /// Envia; `alternate` (⌘ + Enter) faz o oposto da preferência quando o agente está trabalhando.
    var onSend: (_ alternate: Bool) -> Void
    /// ⌥ + ↑ com o compositor vazio: volta a última mensagem da fila para edição.
    var onEditQueued: () -> Bool = { false }
    /// ⌃ + Enter: envia agora a primeira mensagem da fila.
    var onSendQueuedNow: () -> Bool = { false }
    var focusToken: Int
    var accessibilityLabel: String
    /// Gatilho `/`, `$`, `:`, `@` ou `#` sob o cursor (ou `nil`), a cada mudança de texto ou seleção.
    var onTrigger: (ComposerTrigger?) -> Void = { _ in }
    /// Teclas do menu aberto; devolve `true` quando o menu tratou a tecla.
    var onMenuKey: (ComposerMenuKey) -> Bool = { _ in false }
    /// ↑ (`true`) ou ↓ (`false`) fora do menu: percorre os prompts anteriores; devolve `true` se tratou.
    var onHistory: (_ up: Bool) -> Bool = { _ in false }
    /// Tab com o compositor vazio: aceita a sugestão do próximo prompt.
    var onAcceptSuggestion: () -> Bool = { false }
    /// O editor ganhou ou perdeu o foco do teclado.
    var onFocus: (Bool) -> Void = { _ in }
    /// Posição do cursor a aplicar depois de uma troca de texto feita pelo menu.
    var pendingCursor: Binding<Int?> = .constant(nil)
    var font = FontPreferences()
    /// Arquivos, imagens e textos grandes colados, ou texto grande arrastado; devolve `true` quando virou anexo.
    var onPaste: (ComposerPaste) -> Bool = { _ in false }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    /// Família, tamanho e espaçamento escolhidos em Configurações, aplicados a todo o texto.
    private func applyTypography(to textView: SubmitTextView) {
        let style = WorkstationTokens.Typography.composer
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = style.lineHeight - style.size * 1.2 + font.lineSpacing.extraPoints
        textView.font = font.composerNSFont(base: style.size)
        textView.defaultParagraphStyle = paragraph
        let length = textView.textStorage?.length ?? 0
        textView.textStorage?.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: length))
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder

        let textView = SubmitTextView()
        textView.delegate = context.coordinator
        textView.coordinator = context.coordinator
        textView.isRichText = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.textColor = NSColor(WorkstationTokens.Palette.text)
        textView.insertionPointColor = NSColor(WorkstationTokens.Palette.accent)
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.textContainerInset = NSSize(width: 0, height: Size.space2)
        textView.textContainer?.lineFragmentPadding = 0
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.placeholder = placeholder
        textView.setAccessibilityLabel(accessibilityLabel)
        textView.setAccessibilityIdentifier("composer")
        textView.string = text
        applyTypography(to: textView)
        scroll.documentView = textView
        context.coordinator.textView = textView
        context.coordinator.lastFont = font
        DispatchQueue.main.async { context.coordinator.recalculateHeight() }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scroll.documentView as? SubmitTextView else { return }
        if textView.string != text, !textView.hasMarkedText() {
            // Sincronização vinda do modelo: o AppKit notifica a seleção ao trocar o texto,
            // mas essa notificação não deve escrever estado do SwiftUI durante a atualização.
            context.coordinator.isSyncingFromModel = true
            textView.string = text
            context.coordinator.isSyncingFromModel = false
            context.coordinator.scheduleStateSync()
        }
        if let cursor = pendingCursor.wrappedValue {
            let location = min(cursor, (textView.string as NSString).length)
            DispatchQueue.main.async {
                textView.setSelectedRange(NSRange(location: location, length: 0))
                self.pendingCursor.wrappedValue = nil
            }
        }
        textView.placeholder = placeholder
        textView.setAccessibilityLabel(accessibilityLabel)
        if context.coordinator.lastFont != font {
            context.coordinator.lastFont = font
            applyTypography(to: textView)
            textView.refreshHint(styleChanged: true)
            context.coordinator.scheduleStateSync()
        }
        if context.coordinator.lastFocusToken != focusToken {
            context.coordinator.lastFocusToken = focusToken
            DispatchQueue.main.async { textView.window?.makeFirstResponder(textView) }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ComposerTextView
        weak var textView: SubmitTextView?
        var lastFocusToken: Int
        var lastFont: FontPreferences?
        /// Verdadeiro enquanto `updateNSView` troca o texto sozinho; suprime o relatório de gatilho síncrono.
        var isSyncingFromModel = false
        private var lastMeasure: Measure?
        private var lastReport: (text: String, range: NSRange)?
        /// Medições de altura feitas de fato; usado pelos testes.
        private(set) var heightMeasurements = 0

        /// Tudo o que decide a altura do texto; com os mesmos valores, a medida anterior vale.
        private struct Measure: Equatable {
            var text: String
            var width: CGFloat
            var inset: NSSize
            var font: NSFont?
            var paragraph: NSParagraphStyle?
        }

        init(_ parent: ComposerTextView) {
            self.parent = parent
            self.lastFocusToken = parent.focusToken
        }

        func textDidChange(_ notification: Notification) {
            guard let textView else { return }
            if parent.text != textView.string { parent.text = textView.string }
            recalculateHeight()
            reportTrigger()
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !isSyncingFromModel else { return }
            reportTrigger()
        }

        /// Leva gatilho e altura para o próximo ciclo do run loop, fora da passagem de atualização da view.
        func scheduleStateSync() {
            DispatchQueue.main.async {
                self.reportTrigger()
                self.recalculateHeight()
            }
        }

        func reportTrigger() {
            guard let textView, !textView.hasMarkedText() else { return }
            let range = textView.selectedRange()
            // O AppKit avisa a seleção e o texto na mesma tecla: o segundo aviso igual não precisa ser relatado.
            if let lastReport, lastReport.range == range, lastReport.text == textView.string { return }
            lastReport = (textView.string, range)
            parent.onTrigger(range.length == 0 ? ComposerTrigger.detect(in: textView.string, cursor: range.location) : nil)
        }

        func recalculateHeight() {
            guard let textView, let container = textView.textContainer, let layout = textView.layoutManager else { return }
            let measure = Measure(text: textView.string, width: container.size.width, inset: textView.textContainerInset,
                                  font: textView.font, paragraph: textView.defaultParagraphStyle)
            guard measure != lastMeasure else { return }
            lastMeasure = measure
            heightMeasurements += 1
            layout.ensureLayout(for: container)
            let used = layout.usedRect(for: container).height + textView.textContainerInset.height * 2
            let clamped = min(max(used, WorkstationTokens.Size.composerTextMinHeight), WorkstationTokens.Size.composerTextMaxHeight)
            if abs(parent.height - clamped) > 0.5 { parent.height = clamped }
        }

        func handleReturn(command: Bool, shift: Bool) -> Bool {
            guard let textView else { return false }
            switch ComposerInput.resolveReturn(command: command, shift: shift, hasMarkedText: textView.hasMarkedText(), canSend: parent.canSend()) {
            case .send:
                if parent.text != textView.string { parent.text = textView.string }
                parent.onSend(command)
                return true
            case .ignore:
                NSSound.beep()
                return true
            case .insertNewline, .passThrough:
                return false
            }
        }
    }
}

/// Teclas que o menu do compositor intercepta quando está aberto.
enum ComposerMenuKey {
    case up, down, accept, dismiss

    init?(keyCode: UInt16) {
        switch keyCode {
        case 126: self = .up
        case 125: self = .down
        case 36, 76, 48: self = .accept
        case 53: self = .dismiss
        default: return nil
        }
    }
}

final class SubmitTextView: NSTextView {
    weak var coordinator: ComposerTextView.Coordinator?
    var placeholder = "" { didSet { refreshHint() } }
    override var string: String { didSet { refreshHint() } }
    /// Texto de ajuda visível na última decisão; vazio quando há texto escrito.
    private var shownHint = ""
    /// Pinturas pedidas por causa do texto de ajuda; usado pelos testes.
    private(set) var hintPaints = 0

    /// Pede pintura só quando o texto de ajuda visível muda. O texto escrito é pintado pelo próprio AppKit.
    func refreshHint(styleChanged: Bool = false) {
        let hint = string.isEmpty ? placeholder : ""
        guard hint != shownHint || (styleChanged && !hint.isEmpty) else { return }
        shownHint = hint
        hintPaints += 1
        needsDisplay = true
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { reportFocus(true) }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let accepted = super.resignFirstResponder()
        if accepted { reportFocus(false) }
        return accepted
    }

    /// Fora do ciclo atual: o foco pode mudar no meio de uma atualização do SwiftUI.
    private func reportFocus(_ focused: Bool) {
        Task { @MainActor [weak coordinator] in coordinator?.parent.onFocus(focused) }
    }

    override func didChangeText() {
        refreshHint()
        super.didChangeText()
    }

    override func keyDown(with event: NSEvent) {
        let isReturn = event.keyCode == 36 || event.keyCode == 76
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if !hasMarkedText(), flags.subtracting([.numericPad, .function]).isEmpty, let key = ComposerMenuKey(keyCode: event.keyCode),
           coordinator?.parent.onMenuKey(key) == true { return }
        if event.keyCode == 126, flags.contains(.option), string.isEmpty, coordinator?.parent.onEditQueued() == true { return }
        if !hasMarkedText(), flags.subtracting([.numericPad, .function]).isEmpty {
            if event.keyCode == 48, string.isEmpty, coordinator?.parent.onAcceptSuggestion() == true { return }
            // ↑ só no início do texto (ou vazio), ↓ só no fim: no meio de um texto longo, as setas movem o cursor.
            let range = selectedRange()
            if event.keyCode == 126, range.location == 0, range.length == 0, coordinator?.parent.onHistory(true) == true { return }
            if event.keyCode == 125, range.location == (string as NSString).length, coordinator?.parent.onHistory(false) == true { return }
        }
        if isReturn, flags.contains(.control), !hasMarkedText(), coordinator?.parent.onSendQueuedNow() == true { return }
        if isReturn, !hasMarkedText() {
            if coordinator?.handleReturn(command: flags.contains(.command), shift: flags.contains(.shift)) == true { return }
        }
        super.keyDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let isReturn = event.keyCode == 36 || event.keyCode == 76
        if isReturn, event.modifierFlags.contains(.command), window?.firstResponder === self {
            return coordinator?.handleReturn(command: true, shift: event.modifierFlags.contains(.shift)) ?? false
        }
        return super.performKeyEquivalent(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !placeholder.isEmpty else { return }
        placeholderText.draw(with: placeholderRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    /// Uma linha só, com reticências quando não cabe.
    var placeholderText: NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        return NSAttributedString(string: placeholder, attributes: [
            .font: font ?? .systemFont(ofSize: 16),
            .foregroundColor: NSColor(WorkstationTokens.Palette.textSecondary),
            .paragraphStyle: paragraph,
        ])
    }

    var placeholderRect: NSRect {
        let x = textContainerInset.width + (textContainer?.lineFragmentPadding ?? 5)
        return NSRect(x: x, y: textContainerInset.height, width: max(0, bounds.width - x * 2), height: ceil(placeholderText.size().height))
    }

    override func accessibilityPlaceholderValue() -> String? { placeholder }

    override func paste(_ sender: Any?) {
        if let paste = Self.attachment(from: .general, largeTextOnly: true), coordinator?.parent.onPaste(paste) == true { return }
        super.paste(sender)
    }

    /// Só texto e links: arquivos e imagens arrastados são da conversa inteira (`AttachmentDropView`).
    /// O `NSTextView` ainda usa os nomes antigos dos tipos.
    private static let textDragTypes: Set<NSPasteboard.PasteboardType> = [
        .string, .URL, .init("public.url"), .init("NSStringPboardType"), .init("Apple URL pasteboard type"), .init("WebURLsWithTitlesPboardType"),
    ]

    override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
        super.acceptableDragTypes.filter(Self.textDragTypes.contains)
    }

    /// O AppKit só registra os tipos com a view na janela, e deixaria para depois do primeiro foco.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { updateDragTypeRegistration() }
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        if let paste = Self.attachment(from: sender.draggingPasteboard, largeTextOnly: true), case .largeText = paste,
           coordinator?.parent.onPaste(paste) == true { return true }
        return super.performDragOperation(sender)
    }

    /// Arquivos primeiro; imagem só sem texto junto; texto só quando é grande demais para o compositor.
    static func attachment(from pasteboard: NSPasteboard, largeTextOnly: Bool) -> ComposerPaste? {
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty { return .files(urls) }
        let text = pasteboard.string(forType: .string)
        if text == nil, let data = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff) { return .image(data) }
        if let text, AttachmentPolicy.shouldAttachPaste(text) { return .largeText(text) }
        return nil
    }
}
