import SwiftUI
import Domain

/// Quantos blocos de cada resposta a conversa já mostrou, para cada bloco surgir uma vez só: a linha que volta
/// à tela pela rolagem e o bloco que cresce não repetem. Não é observada, para marcar não refazer nada.
@MainActor
final class BlockFadeMemory {
    private var shown: [UUID: Int] = [:]
    private var seeded = false

    /// Mensagens que já existiam quando a conversa abriu: `nil` para as terminadas e o texto para a resposta em andamento.
    /// Só a primeira chamada vale.
    func seed(_ history: [UUID: String?]) {
        guard !seeded else { return }
        seeded = true
        absorb(history)
    }

    /// O que chegou enquanto a janela não animava conta como já mostrado.
    func absorb(_ messages: [UUID: String?]) {
        for (message, streaming) in messages {
            guard let text = streaming else { shown[message] = .max; continue }
            shown[message] = max(shown[message, default: 0], text.isEmpty ? 0 : MarkdownParser.parse(text).count)
        }
    }

    func shouldFade(_ message: UUID, block: Int, reduceMotion: Bool) -> Bool {
        !reduceMotion && block >= shown[message, default: 0]
    }

    func markShown(_ message: UUID, block: Int) {
        shown[message] = max(shown[message, default: 0], block + 1)
    }
}

extension EnvironmentValues {
    /// Memória da conversa aberta; sem ela, nada surge aos poucos.
    @Entry var blockFadeMemory: BlockFadeMemory?
    /// Mensagem cujo texto está sendo desenhado.
    @Entry var blockFadeMessage: UUID?
}

/// Faz um bloco novo surgir: só a opacidade anima, sem mexer no layout.
struct BlockFadeIn: ViewModifier {
    let index: Int
    @Environment(\.blockFadeMemory) private var memory
    @Environment(\.blockFadeMessage) private var message
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.windowPresentation) private var window
    @State private var appeared = false

    private var isStill: Bool { reduceMotion || window?.moves == false }

    private var isPending: Bool {
        guard !appeared, let memory, let message else { return false }
        return memory.shouldFade(message, block: index, reduceMotion: isStill)
    }

    func body(content: Content) -> some View {
        let opacity: Double = isPending ? 0 : 1
        content
            .animation(isStill ? nil : .easeOut(duration: Tokens.Motion.blockFade)) { $0.opacity(opacity) }
            .onAppear {
                if let message { memory?.markShown(message, block: index) }
                appeared = true
            }
    }
}
