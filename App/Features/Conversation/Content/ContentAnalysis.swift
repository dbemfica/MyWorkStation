import Foundation
import Observation
import Domain

/// Texto de uma mensagem com o formato detectado e os dados que o renderizador precisa, prontos para desenhar.
struct PreparedContent: Sendable {
    let text: String
    /// Formato detectado, mesmo sem renderizador registrado para ele.
    let format: ContentFormatID
    let renderer: any ContentRenderer
    let value: any Sendable
    /// Estado de que a próxima versão do texto parte.
    var progress: (any Sendable)?
}

/// Últimas análises por mensagem, para a linha que volta à tela não analisar de novo. Guarda uma versão por mensagem
/// e descarta a menos usada ao passar do limite.
@MainActor
final class ContentCache {
    static let shared = ContentCache(limit: 4_000_000)

    private var entries: CostLimitedCache<UUID, PreparedContent>

    /// Soma dos textos guardados, em bytes; os blocos têm tamanho proporcional.
    var size: Int { entries.size }

    init(limit: Int) { entries = CostLimitedCache(limit: limit) }

    func content(for text: String, message: UUID) -> PreparedContent? {
        entries.value(for: message).flatMap { $0.text == text ? $0 : nil }
    }

    func store(_ content: PreparedContent, message: UUID) {
        entries.store(content, for: message, cost: content.text.utf8.count)
    }
}

/// Conta o que chegou à tela depois de lido em segundo plano. A linha cresce sem que a sessão mude, e quem segue o
/// fim da conversa precisa saber disso.
@MainActor
@Observable
final class LateContent {
    /// Análises de texto.
    private(set) var arrivals = 0
    /// Arquivos de turnos. Contados à parte: um turno antigo também os lê ao voltar à tela, e isso não é novidade.
    private(set) var turnFiles = 0
    func arrived() { arrivals += 1 }
    func turnFilesArrived() { turnFiles += 1 }
}

/// Análise do texto de uma linha da conversa. Texto curto é analisado na hora, e o longo que aparece pela primeira vez, também, mas sem as cores do código. Texto longo que já tinha uma versão na
/// tela é analisado em segundo plano, e a versão anterior continua visível até a nova ficar pronta.
@MainActor
@Observable
final class ContentAnalysis {
    /// Tamanho, em bytes, a partir do qual a análise sai da thread principal.
    static let backgroundSize = 4_000

    /// Avisa a linha de que a análise em segundo plano terminou.
    private(set) var version = 0
    @ObservationIgnored private var current: (message: UUID, content: PreparedContent)?
    @ObservationIgnored private var running: (message: UUID, text: String)?
    @ObservationIgnored private var waiting: (message: UUID, text: String, registry: ContentRendererRegistry)?
    @ObservationIgnored private let cache: ContentCache

    init(cache: ContentCache = .shared) { self.cache = cache }

    func content(for text: String, message: UUID, registry: ContentRendererRegistry) -> PreparedContent {
        _ = version
        if let current, current.message == message, current.content.text == text { return current.content }
        if let known = cache.content(for: text, message: message) {
            current = (message, known)
            return known
        }
        if let current, current.message == message, text.utf8.count >= Self.backgroundSize {
            if let running, running.message == message, running.text == text {
                waiting = nil
            } else {
                waiting = (message, text, registry)
                startNext()
            }
            return current.content
        }
        waiting = nil
        let content = text.utf8.count >= Self.backgroundSize ? registry.prepareFirstDisplay(text) : registry.prepare(text)
        current = (message, content)
        cache.store(content, message: message)
        return content
    }

    private func startNext() {
        guard running == nil, let (message, text, registry) = waiting else { return }
        waiting = nil
        running = (message, text)
        let previous = current?.message == message ? current?.content : nil
        Task.detached(priority: .userInitiated) { [weak self] in
            let content = previous.map { registry.prepare(text, after: $0) } ?? registry.prepare(text)
            await self?.finish(content, message: message)
        }
    }

    private func finish(_ content: PreparedContent, message: UUID) {
        running = nil
        // A linha pode ter passado a mostrar outra mensagem, ou o mesmo texto já ter chegado por outro caminho.
        if current?.message == message {
            current = (message, content)
            cache.store(content, message: message)
            version += 1
        }
        startNext()
    }
}
