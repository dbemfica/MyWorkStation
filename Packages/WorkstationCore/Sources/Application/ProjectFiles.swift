import Foundation
import Observation
import Domain

/// Arquivos de um projeto, com caminhos relativos à pasta; os terminados em `/` são pastas.
public protocol ProjectFilesPort: Sendable {
    func files(in directory: String) async throws -> [String]
}

/// Busca do menu `@`. A lista é lida quando o menu abre; cada tecla só procura nela, fora da thread principal.
@MainActor
@Observable
public final class ProjectFilesController {
    private struct Shown: Equatable {
        var session: SessionID
        var entries: [ProjectEntry]
    }

    private var shown: Shown?
    @ObservationIgnored private var open: (session: SessionID, directory: String)?
    @ObservationIgnored private var query = ""
    /// Cresce a cada busca: o resultado de uma busca antiga é descartado.
    @ObservationIgnored private var request = 0
    @ObservationIgnored private var loading: Task<Void, Never>?
    /// Do mais antigo ao mais recente.
    @ObservationIgnored private var cache: [(directory: String, index: ProjectFileIndex)] = []
    @ObservationIgnored private var current: ProjectFileIndex?
    @ObservationIgnored private let port: any ProjectFilesPort
    @ObservationIgnored private let cacheLimit: Int
    private nonisolated static let resultLimit = 12

    public init(port: any ProjectFilesPort, cacheLimit: Int = 16 * 1024 * 1024) {
        self.port = port
        self.cacheLimit = cacheLimit
    }

    var cachedDirectories: [String] { cache.map(\.directory) }

    public func results(for session: SessionID) -> [ProjectEntry] {
        shown.flatMap { $0.session == session ? $0.entries : nil } ?? []
    }

    public func show(_ query: String, in directory: String, for session: SessionID) {
        self.query = query
        if open?.session != session || open?.directory != directory {
            open = (session, directory)
            if shown != nil { shown = nil }
            // A lista guardada serve enquanto a nova é lida.
            current = cache.last { $0.directory == directory }?.index
            load(directory)
        }
        search()
    }

    public func close(for session: SessionID) {
        guard open?.session == session else { return }
        open = nil
        current = nil
        request += 1
        loading?.cancel()
        loading = nil
        if shown != nil { shown = nil }
    }

    private func load(_ directory: String) {
        loading?.cancel()
        loading = Task { [weak self, port] in
            guard let files = try? await port.files(in: directory), !Task.isCancelled else { return }
            let index = await Task.detached(priority: .userInitiated) { ProjectFileIndex(files: files) }.value
            guard !Task.isCancelled, let self, self.open?.directory == directory else { return }
            self.current = index
            self.store(index, for: directory)
            self.search()
        }
    }

    private func store(_ index: ProjectFileIndex, for directory: String) {
        cache.removeAll { $0.directory == directory }
        cache.append((directory, index))
        while cache.reduce(0, { $0 + $1.index.byteCount }) > cacheLimit { cache.removeFirst() }
    }

    private func search() {
        guard let index = current, let session = open?.session else { return }
        request += 1
        let request = request, query = query
        Task { [weak self] in
            let entries = await Task.detached(priority: .userInitiated) { index.search(query, limit: Self.resultLimit) }.value
            guard let self, self.request == request else { return }
            let new = Shown(session: session, entries: entries)
            if self.shown != new { self.shown = new }
        }
    }
}
