import SwiftUI
import Testing
import Domain

@MainActor
@Suite("Renderizadores de conteúdo")
struct ContentRendererRegistryTests {
    private struct ShoutFormat: ContentFormat {
        let id = ContentFormatID("shout")
        func matches(_ text: String) -> Bool { text.hasSuffix("!!!") }
    }

    private struct ShoutRenderer: ContentRenderer {
        let format = ContentFormatID("shout")
        func body(for text: String) -> AnyView { AnyView(Text(text)) }
    }

    @Test func choosesRendererByDetectedFormat() {
        let registry = ContentRendererRegistry.standard
        #expect(registry.renderer(for: "# Título").format == .markdown)
        #expect(registry.renderer(for: "Só uma frase.").format == .plain)
    }

    @Test func newFormatPlugsInWithoutTouchingTheStandardOnes() {
        let registry = ContentRendererRegistry.standard.registering(format: ShoutFormat(), renderer: ShoutRenderer())
        #expect(registry.renderer(for: "ATENÇÃO!!!").format == ContentFormatID("shout"))
        #expect(registry.renderer(for: "- item").format == .markdown)
        #expect(registry.renderer(for: "oi").format == .plain)
    }

    @Test func formatWithoutRendererFallsBackToPlain() {
        let formats = ContentFormatRegistry.standard.registering(ShoutFormat())
        let registry = ContentRendererRegistry(formats: formats, renderers: [], fallback: PlainTextRenderer())
        #expect(registry.renderer(for: "grito!!!").format == .plain)
    }
}

@MainActor
@Suite("Cópia de blocos de código")
struct CodeCopyTests {
    private final class SilentVoice: ConversationSpeech {
        func speak(_ text: String, completion: @escaping @MainActor () -> Void) -> Bool { false }
        func stop() {}
    }

    @Test func copiesOnlyTheCodeAndReportsFailure() {
        var copied: String?
        let success = ConversationActions(copy: { copied = $0; return true }, speech: SilentVoice())
        #expect(success.copyCode("let a = 1") == "Código copiado")
        #expect(copied == "let a = 1")
        let failure = ConversationActions(copy: { _ in false }, speech: SilentVoice())
        #expect(failure.copyCode("x") == "Não foi possível copiar o código.")
    }
}
