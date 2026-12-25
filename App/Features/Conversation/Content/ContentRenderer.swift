import SwiftUI
import Domain

/// Desenha o texto de uma mensagem em um formato específico. Para suportar um
/// formato novo: implemente `ContentFormat` no domínio, implemente este
/// protocolo com o mesmo `format` e registre o par em `ContentRendererRegistry`.
@MainActor
protocol ContentRenderer: Sendable {
    var format: ContentFormatID { get }
    func body(for text: String) -> AnyView
    /// Trabalho pesado, feito uma vez por versão do texto e fora da thread principal quando o texto é longo.
    nonisolated func prepare(_ text: String) -> any Sendable
    /// Só o necessário para o primeiro desenho de um texto longo, na thread principal; o resto a view busca depois.
    nonisolated func prepareFirstDisplay(_ text: String) -> any Sendable
    /// Desenha com o que `prepare` ou `prepareFirstDisplay` devolveu.
    func body(for content: PreparedContent) -> AnyView
}

extension ContentRenderer {
    nonisolated func prepare(_ text: String) -> any Sendable { () }
    nonisolated func prepareFirstDisplay(_ text: String) -> any Sendable { prepare(text) }
    func body(for content: PreparedContent) -> AnyView { body(for: content.text) }
}

/// Liga a detecção de formato (domínio) ao renderizador correspondente.
@MainActor
struct ContentRendererRegistry {
    private nonisolated let formats: ContentFormatRegistry
    private nonisolated let renderers: [ContentFormatID: any ContentRenderer]
    private nonisolated let fallback: any ContentRenderer

    init(formats: ContentFormatRegistry, renderers: [any ContentRenderer], fallback: any ContentRenderer) {
        self.formats = formats
        self.renderers = Dictionary(renderers.map { ($0.format, $0) }, uniquingKeysWith: { _, last in last })
        self.fallback = fallback
    }

    static let standard = ContentRendererRegistry(
        formats: .standard,
        renderers: [MarkdownRenderer(), PlainTextRenderer()],
        fallback: PlainTextRenderer()
    )

    func registering(format: any ContentFormat, renderer: any ContentRenderer) -> ContentRendererRegistry {
        ContentRendererRegistry(
            formats: formats.registering(format),
            renderers: Array(renderers.values) + [renderer],
            fallback: fallback
        )
    }

    /// Renderizador do formato detectado; sem renderizador registrado, texto puro.
    nonisolated func renderer(for text: String) -> any ContentRenderer {
        renderers[formats.detect(text)] ?? fallback
    }

    nonisolated func prepare(_ text: String) -> PreparedContent {
        let renderer = renderer(for: text)
        return PreparedContent(text: text, renderer: renderer, value: renderer.prepare(text))
    }

    nonisolated func prepareFirstDisplay(_ text: String) -> PreparedContent {
        let renderer = renderer(for: text)
        return PreparedContent(text: text, renderer: renderer, value: renderer.prepareFirstDisplay(text))
    }
}

/// Texto exatamente como chegou, sem interpretar marcação.
struct PlainTextRenderer: ContentRenderer {
    let format = ContentFormatID.plain

    func body(for text: String) -> AnyView {
        AnyView(Text(verbatim: text.isEmpty ? " " : text).fixedSize(horizontal: false, vertical: true)
            .modifier(BlockFadeIn(index: 0)))
    }
}

/// Conteúdo de uma mensagem do agente: detecta o formato e delega ao renderizador.
struct MessageContentView: View {
    let text: String
    let messageID: UUID
    var registry: ContentRendererRegistry = .standard
    @State private var analysis = ContentAnalysis()
    @Environment(LateContent.self) private var late: LateContent?

    var body: some View {
        let content = analysis.content(for: text, message: messageID, registry: registry)
        content.renderer.body(for: content)
            .environment(\.blockFadeMessage, messageID)
            .onChange(of: analysis.version) { late?.arrived() }
    }
}
