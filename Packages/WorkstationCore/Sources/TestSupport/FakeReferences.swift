import Foundation
import Domain
import Application

/// Referências sintéticas por repositório. `hold` segura as leituras do repositório até `release`.
public final class FakeReferences: RepositoryReferencesPort, @unchecked Sendable {
    private let lock = NSLock()
    private var _open: [String: [RepositoryReference]]
    private var _closed: [String: [RepositoryReference]]
    private var _calls: [String] = []
    private var _failure: WorkError?
    private var held: Set<String> = []

    public init(open: [String: [RepositoryReference]] = [:], closed: [String: [RepositoryReference]] = [:]) {
        _open = open
        _closed = closed
    }

    /// `open <repo>` ou `closed <repo> <texto>`, na ordem.
    public var calls: [String] { lock.withLock { _calls } }
    public var failure: WorkError? {
        get { lock.withLock { _failure } }
        set { lock.withLock { _failure = newValue } }
    }
    public func hold(_ repository: String) { lock.withLock { _ = held.insert(repository) } }
    public func release(_ repository: String) { lock.withLock { _ = held.remove(repository) } }

    private func wait(_ call: String, _ repository: String) async throws {
        lock.withLock { _calls.append(call) }
        while lock.withLock({ held.contains(repository) }) { try? await Task.sleep(for: .milliseconds(2)) }
        if let failure { throw failure }
    }

    public func openReferences(repository: String) async throws -> [RepositoryReference] {
        try await wait("open \(repository)", repository)
        return lock.withLock { _open[repository] ?? [] }
    }

    public func closedReferences(repository: String, query: ReferenceQuery) async throws -> [RepositoryReference] {
        try await wait("closed \(repository) \(query.text)", repository)
        return ReferenceSearch.results(lock.withLock { _closed[repository] ?? [] }, query: query)
    }
}
