import SwiftUI
import AppKit
import Domain

/// O que o aviso diz sobre os itens arrastados.
enum AttachmentDropSummary {
    static func text(for item: ComposerPaste) -> UIText {
        switch item {
        case .image: return UIText(.conversationDropImage)
        case .largeText: return UIText(.conversationDropText)
        case .files(let urls):
            let folders = urls.filter(\.hasDirectoryPath).count
            if folders == urls.count { return UIText(.conversationDropFolders(count: folders)) }
            if folders > 0 { return UIText(.conversationDropItems(count: urls.count)) }
            let onlyImages = urls.allSatisfy { AttachmentPolicy.imageMediaType(forExtension: $0.pathExtension) != nil }
            return UIText(onlyImages ? .conversationDropImages(count: urls.count) : .conversationDropFiles(count: urls.count))
        }
    }
}

/// Destino de arquivos e imagens arrastados. Fica por cima da conversa e não intercepta cliques nem rolagem.
final class AttachmentDropView: NSView {
    /// Resumo do que está sobre a conversa; `nil` quando sai, é cancelado ou é solto.
    var onSummary: (UIText?) -> Void = { _ in }
    var onDrop: (ComposerPaste) -> Void = { _ in }
    private var isHovering = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL, .png, .tiff])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) não é usado") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard let item = Self.item(in: sender) else { return [] }
        isHovering = true
        onSummary(AttachmentDropSummary.text(for: item))
        return .copy
    }

    /// Chega a cada movimento do ponteiro: não lê os itens de novo.
    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation { isHovering ? .copy : [] }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) { endHover() }

    override func draggingEnded(_ sender: any NSDraggingInfo) { endHover() }

    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool { true }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        endHover()
        guard let item = Self.item(in: sender) else { return false }
        onDrop(item)
        return true
    }

    private func endHover() {
        guard isHovering else { return }
        isHovering = false
        onSummary(nil)
    }

    /// Texto fica com o campo de texto, mesmo quando é grande.
    private static func item(in sender: any NSDraggingInfo) -> ComposerPaste? {
        switch SubmitTextView.attachment(from: sender.draggingPasteboard, largeTextOnly: true) {
        case .files(let urls)?: .files(urls)
        case .image(let data)?: .image(data)
        case .largeText?, nil: nil
        }
    }
}

private struct AttachmentDropTarget: NSViewRepresentable {
    let onHover: (UIText?) -> Void
    let onDrop: (ComposerPaste) -> Void

    func makeNSView(context: Context) -> AttachmentDropView {
        let view = AttachmentDropView()
        view.setAccessibilityElement(false)
        return view
    }

    func updateNSView(_ view: AttachmentDropView, context: Context) {
        view.onSummary = onHover
        view.onDrop = onDrop
    }
}

/// Aceita anexos arrastados sobre o conteúdo e avisa enquanto estão em cima dele.
/// O estado do arraste mora aqui: a conversa e o compositor não são refeitos.
struct AttachmentDropArea: ViewModifier {
    let onDrop: (ComposerPaste) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var summary: UIText?

    func body(content: Content) -> some View {
        content
            .overlay {
                ZStack {
                    if let summary { AttachmentDropOverlay(summary: summary).transition(.opacity) }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: Tokens.Motion.transition), value: summary)
                .allowsHitTesting(false)
            }
            .overlay { AttachmentDropTarget(onHover: { summary = $0 }, onDrop: onDrop) }
    }
}

/// Aviso de que soltar ali anexa os itens à mensagem.
private struct AttachmentDropOverlay: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let summary: UIText

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Size.radiusBubble)
        ZStack {
            Palette.canvas.opacity(reduceTransparency ? 1 : 0.84)
            shape.fill(Palette.accent.opacity(0.06))
                .overlay(shape.strokeBorder(Palette.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [8, 7])))
                .padding(Size.space2)
            VStack(spacing: Size.space2) {
                Image(systemName: "paperclip")
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(Palette.accent)
                    .frame(width: 64, height: 64)
                    .background(Circle().fill(Palette.accent.opacity(0.14)))
                    .padding(.bottom, Size.space2)
                Text(UIText(.conversationDropToAttach)).type(Typo.sectionTitle).foregroundStyle(Palette.textEmphasis)
                Text(summary).type(Typo.body).foregroundStyle(Palette.textSecondary)
            }
            // Fundo opaco: numa janela estreita, o texto da conversa passaria por trás do aviso.
            .padding(.horizontal, Size.space8)
            .padding(.vertical, Size.space6)
            .background(RoundedRectangle(cornerRadius: Size.radiusCard).fill(Palette.overlay))
            .overlay(RoundedRectangle(cornerRadius: Size.radiusCard).strokeBorder(Palette.componentBorder))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(UIText { [summary = summary] text in .conversationDropToAttachSummary(summary: text(summary)) })
        .accessibilityIdentifier("attachment-drop-overlay")
    }
}
