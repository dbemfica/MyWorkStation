import AppKit
import SwiftUI
import Application
import Domain

/// Blocos seguidos de uma resposta, montados e desmontados juntos. O bloco novo só muda o último trecho.
struct MarkdownChunk: Identifiable, Equatable, Sendable {
    static let size = 8

    /// Posição do primeiro bloco na resposta.
    let id: Int
    let blocks: [MarkdownBlock]

    static func chunks(of blocks: [MarkdownBlock]) -> [MarkdownChunk] {
        stride(from: 0, to: blocks.count, by: size).map { start in
            MarkdownChunk(id: start, blocks: Array(blocks[start..<min(start + size, blocks.count)]))
        }
    }

    /// Uma imagem remota muda de altura ao carregar e seria pedida de novo: o trecho dela fica sempre montado.
    var canRest: Bool { !blocks.contains(where: \.mayLoadImage) }
}

private extension MarkdownBlock {
    var mayLoadImage: Bool {
        switch self {
        case .heading(_, let text), .paragraph(let text): text.contains("![")
        case .codeBlock, .thematicBreak: false
        case .list(_, _, let items): items.contains { $0.text.contains("![") || $0.children.contains(where: \.mayLoadImage) }
        case .quote(let blocks): blocks.contains(where: \.mayLoadImage)
        case .table(let header, _, let rows): header.contains { $0.contains("![") } || rows.contains { $0.contains { $0.contains("![") } }
        }
    }
}

/// Onde um trecho está em relação à área visível da rolagem.
enum ChunkPlace<Content: Equatable & Sendable>: Equatable, Sendable {
    case near
    /// Longe, com o tamanho medido e o que o determinou.
    case away(Measure)

    struct Measure: Equatable, Sendable {
        let content: Content
        let fonts: FontPreferences
        /// Tamanho do trecho montado.
        let size: CGSize
        /// Largura atual. Difere da de `size` quando a coluna muda com o trecho desmontado.
        var width: CGFloat
    }

    /// Medida que ainda vale para o trecho desmontado. Conteúdo ou fonte diferente pede outra, com o trecho montado.
    func resting(_ content: Content, fonts: FontPreferences) -> Measure? {
        guard case .away(let measure) = self, measure.fonts == fonts, measure.content == content else { return nil }
        return measure
    }
}

enum ChunkWindow {
    /// Distância da área visível, em alturas dela, para montar e para desmontar. A folga entre as duas evita que um
    /// trecho na borda seja montado e desmontado sem parar.
    static let mountDistance: CGFloat = 1.5
    static let restDistance: CGFloat = 2.5
    /// Espera a coluna parar de mudar de largura antes de montar os trechos distantes para medi-los de novo.
    static let widthSettling = Duration.milliseconds(300)

    /// `viewport` é a área visível nas coordenadas do trecho; sem rolagem em volta, tudo fica montado.
    static func isNear(height: CGFloat, viewport: CGRect?, isMounted: Bool) -> Bool {
        guard let viewport, viewport.height > 0 else { return true }
        let margin = viewport.height * (isMounted ? restDistance : mountDistance)
        return viewport.minY - margin <= height && viewport.maxY + margin >= 0
    }
}

/// Um trecho da resposta. Longe da área visível, dá lugar a um espaço da mesma altura: cada bloco montado custa em todo
/// quadro de animação e em toda rolagem, e uma resposta longa tem milhares deles.
struct RestingChunk<Content: Equatable & Sendable, Drawn: View>: View {
    let content: Content
    var canRest = true
    @ViewBuilder let drawn: (Content) -> Drawn
    @Environment(\.fontPreferences) private var fonts
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var place = ChunkPlace<Content>.near
    @State private var anchor = ChunkAnchor()

    var body: some View {
        // O VoiceOver lê a resposta inteira em sequência.
        let resting = voiceOver ? nil : place.resting(content, fonts: fonts)
        Group {
            if let resting {
                Color.clear.frame(height: resting.size.height).accessibilityHidden(true)
            } else {
                drawn(content)
                    .background { ChunkAnchorView(anchor: anchor).accessibilityHidden(true) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: ChunkPlace<Content>.self) { [content, fonts] geometry in
            let size = geometry.size
            if ChunkWindow.isNear(height: size.height, viewport: geometry.bounds(of: .scrollView), isMounted: resting == nil) { return .near }
            guard var measure = resting else { return .away(.init(content: content, fonts: fonts, size: size, width: size.width)) }
            measure.width = size.width
            return .away(measure)
        } action: { new in
            // Desmontar perderia a seleção de quem ainda pode copiá-la.
            let staysMounted = resting == nil && (!canRest || anchor.holdsFocus)
            place = staysMounted ? .near : new
        }
        .task(id: resting.flatMap { $0.width == $0.size.width ? nil : $0.width }) {
            guard let resting, resting.width != resting.size.width else { return }
            try? await Task.sleep(for: ChunkWindow.widthSettling)
            if !Task.isCancelled { place = .near }
        }
    }
}

/// Encontra a janela do trecho e a área que ele ocupa nela.
@MainActor
final class ChunkAnchor {
    weak var view: NSView?

    /// O foco do teclado, e com ele a seleção, está num texto do trecho.
    var holdsFocus: Bool {
        guard let view, let focused = view.window?.firstResponder as? NSView, focused !== view.window?.contentView else { return false }
        let area = view.convert(view.bounds, to: nil)
        return area.contains(focused.convert(focused.bounds, to: nil).insetBy(dx: 1, dy: 1))
    }
}

private struct ChunkAnchorView: NSViewRepresentable {
    let anchor: ChunkAnchor

    func makeNSView(context: Context) -> NSView {
        let view = PassthroughView()
        anchor.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) { anchor.view = view }

    private final class PassthroughView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
