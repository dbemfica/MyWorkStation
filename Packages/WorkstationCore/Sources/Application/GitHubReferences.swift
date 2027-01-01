import Foundation
import Observation
import Domain

/// Repositório em que o menu `#` procura. O nome fica vazio quando a fonte procura em todos os projetos.
public struct ReferenceTarget: Hashable, Sendable {
    public var repository: String
    /// `false` quando o repositório não é o da pasta da sessão.
    public var isSessionRepository: Bool
    public init(repository: String, isSessionRepository: Bool) {
        self.repository = repository
        self.isSessionRepository = isSessionRepository
    }
}

/// Busca do menu `#` em uma fonte (GitHub ou Azure DevOps). Os abertos são lidos quando o menu abre e cada tecla só filtra a lista.
/// Os fechados só são consultados quando o usuário pede.
@MainActor
@Observable
public final class ReferencesController {
    public enum Status: Hashable, Sendable {
        case loading, empty, disconnected
        case failed(AppText)
    }

    public struct Menu: Hashable, Sendable {
        public var target: ReferenceTarget
        public var items: [RepositoryReference] = []
        public var status: Status?
        /// Os fechados ainda não foram pedidos.
        public var canShowClosed = false
    }

    private struct Shown: Equatable {
        var session: SessionID
        var menu: Menu
    }

    /// Menu aberto. Cada abertura cria outra instância: a resposta de uma abertura anterior não a altera.
    private final class Opening {
        let session: SessionID
        let directory: String?
        var query: ReferenceQuery
        var target: ReferenceTarget?
        var isConnected = true
        var open: [RepositoryReference] = []
        var isLoadingOpen = true
        var openError: AppText?
        var showsClosed = false
        /// Tudo o que as buscas desta abertura já trouxeram.
        var closed: [String: RepositoryReference] = [:]
        var searched: Set<ReferenceQuery> = []
        var isLoadingRecent = false
        /// Há uma busca para o texto atual em espera ou em andamento.
        var isSearching = false
        var closedError: AppText?
        var reading: Task<Void, Never>?
        var recent: Task<Void, Never>?
        var searching: Task<Void, Never>?

        init(session: SessionID, directory: String?, query: ReferenceQuery) {
            self.session = session
            self.directory = directory
            self.query = query
        }

        func cancel() {
            reading?.cancel()
            recent?.cancel()
            searching?.cancel()
        }
    }

    private var shown: Shown?
    @ObservationIgnored private var opening: Opening?
    @ObservationIgnored private var account: String?
    /// Do mais antigo ao mais recente.
    @ObservationIgnored private var cache: [(repository: String, items: [RepositoryReference])] = []
    @ObservationIgnored private let target: @MainActor (_ directory: String?) async -> ReferenceTarget?
    @ObservationIgnored private let port: @MainActor () -> (any RepositoryReferencesPort)?
    @ObservationIgnored private let describe: @MainActor (any Error) -> AppText
    @ObservationIgnored private let debounce: Duration
    @ObservationIgnored private let cacheLimit: Int

    /// `target` devolve o repositório da pasta ou o alternativo; `nil` quando não há nenhum.
    public init(target: @escaping @MainActor (_ directory: String?) async -> ReferenceTarget?,
                port: @escaping @MainActor () -> (any RepositoryReferencesPort)?,
                describe: @escaping @MainActor (any Error) -> AppText,
                debounce: Duration = .milliseconds(300), cacheLimit: Int = 2 * 1024 * 1024) {
        self.target = target
        self.port = port
        self.describe = describe
        self.debounce = debounce
        self.cacheLimit = cacheLimit
    }

    var cachedRepositories: [String] { cache.map(\.repository) }

    public func menu(for session: SessionID) -> Menu? {
        shown.flatMap { $0.session == session ? $0.menu : nil }
    }

    public func show(_ text: String, in directory: String?, for session: SessionID) {
        show(ReferenceQuery(text), in: directory, for: session)
    }

    private func show(_ query: ReferenceQuery, in directory: String?, for session: SessionID) {
        if let opening, opening.session == session, opening.directory == directory {
            guard opening.query != query else { return }
            opening.query = query
            if opening.showsClosed { searchClosed(opening) }
        } else {
            opening?.cancel()
            let new = Opening(session: session, directory: directory, query: query)
            opening = new
            new.reading = Task { [weak self] in await self?.readOpen(new) }
        }
        publish()
    }

    /// "Ver mais": inclui os fechados até o menu fechar.
    public func showClosed(for session: SessionID) {
        guard let opening, opening.session == session, opening.target != nil, !opening.showsClosed else { return }
        opening.showsClosed = true
        opening.isLoadingRecent = true
        opening.recent = Task { [weak self] in
            await self?.readClosed(ReferenceQuery(kind: nil, text: ""), opening)
            opening.isLoadingRecent = false
            self?.publish()
        }
        searchClosed(opening, after: .zero)
        publish()
    }

    public func close(for session: SessionID) {
        guard opening?.session == session else { return }
        end()
    }

    /// Informa a conta conectada; `nil` quando não há conexão. Dados de uma conta não aparecem em outra.
    public func use(account: String?) {
        guard account != self.account else { return }
        let isFirst = self.account == nil
        self.account = account
        cache = []
        let previous = opening
        end()
        // A conta chega pouco depois de a conexão valer. O menu aberto nesse intervalo recomeça, em vez de sumir.
        if isFirst, let previous { show(previous.query, in: previous.directory, for: previous.session) }
    }

    private func end() {
        opening?.cancel()
        opening = nil
        publish()
    }

    // MARK: Leitura

    private func readOpen(_ opening: Opening) async {
        let target = await target(opening.directory)
        guard self.opening === opening else { return }
        opening.target = target
        guard let target else { return }
        guard let port = port() else {
            opening.isConnected = false
            return publish()
        }
        // A lista guardada serve enquanto a nova é lida.
        opening.open = cache.last { $0.repository == target.repository }?.items ?? []
        publish()
        do {
            let items = try await port.openReferences(repository: target.repository)
            guard self.opening === opening else { return }
            opening.open = items
            store(items, for: target.repository)
        } catch {
            guard self.opening === opening else { return }
            opening.openError = describe(error)
        }
        opening.isLoadingOpen = false
        publish()
    }

    private func searchClosed(_ opening: Opening, after delay: Duration? = nil) {
        opening.searching?.cancel()
        opening.closedError = nil
        opening.isSearching = false
        let query = opening.query
        // Sem texto, os encerrados recentes já respondem.
        guard !query.text.isEmpty, !opening.searched.contains(query) else { return }
        opening.isSearching = true
        let delay = delay ?? debounce
        opening.searching = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.readClosed(query, opening)
            // Cancelada, a busca atual já é outra.
            guard !Task.isCancelled else { return }
            opening.isSearching = false
            self?.publish()
        }
    }

    private func readClosed(_ query: ReferenceQuery, _ opening: Opening) async {
        guard self.opening === opening, let target = opening.target, let port = port() else { return }
        do {
            let items = try await port.closedReferences(repository: target.repository, query: query)
            guard self.opening === opening else { return }
            for item in items { opening.closed[item.id] = item }
            opening.searched.insert(query)
        } catch {
            guard self.opening === opening else { return }
            // Uma busca cancelada por outra tecla não é falha.
            if !Task.isCancelled { opening.closedError = describe(error) }
        }
    }

    private func store(_ items: [RepositoryReference], for repository: String) {
        cache.removeAll { $0.repository == repository }
        cache.append((repository, items))
        while cache.reduce(0, { $0 + Self.byteCount($1.items) }) > cacheLimit { cache.removeFirst() }
    }

    private static func byteCount(_ items: [RepositoryReference]) -> Int {
        items.reduce(0) { $0 + $1.title.utf8.count + $1.repository.utf8.count + ($1.url?.absoluteString.utf8.count ?? 0) + 128 }
    }

    // MARK: Publicação

    private func publish() {
        let new = opening.flatMap { opening in Self.menu(opening).map { Shown(session: opening.session, menu: $0) } }
        if shown != new { shown = new }
    }

    private static func menu(_ opening: Opening) -> Menu? {
        guard let target = opening.target else { return nil }
        guard opening.isConnected else { return Menu(target: target, status: .disconnected) }
        // O item buscado agora é mais novo que o da lista.
        let known = opening.open.filter { opening.closed[$0.id] == nil } + opening.closed.values
        let items = ReferenceSearch.results(known, query: opening.query)
        let isSearching = opening.isSearching || opening.isLoadingRecent
        let status: Status? = if let error = opening.closedError ?? opening.openError { .failed(error) }
            else if isSearching || (opening.isLoadingOpen && items.isEmpty) { .loading }
            else if items.isEmpty { .empty }
            else { nil }
        return Menu(target: target, items: items, status: status,
                    canShowClosed: !opening.showsClosed && (!opening.isLoadingOpen || !items.isEmpty)
                        && (opening.openError == nil || !items.isEmpty))
    }
}

public typealias GitHubReferencesController = ReferencesController
