import Foundation
import Domain
import Application

/// Cards atribuídos à pessoa e pull requests para citar no compositor. Só leitura, em todos os projetos
/// que o PAT alcança ou no configurado: `repository` não é usado.
extension AzureDevOpsConnector: RepositoryReferencesPort {
    private static let closedLimit = 30

    public func openReferences(repository: String) async throws -> [RepositoryReference] {
        try await readable(cards: { try await self.listAssigned() }, pulls: { try await self.listPullRequests(repository: nil) })
    }

    public func closedReferences(repository: String, query: ReferenceQuery) async throws -> [RepositoryReference] {
        // Acima de 32 bits o serviço recusa o número: nenhum item o tem.
        if let number = query.number, number > Int(Int32.max) { return [] }
        var cards: (@Sendable () async throws -> [WorkItem])?
        var pulls: (@Sendable () async throws -> [PullRequest])?
        if query.kind == nil || query.kind == .workItem { cards = { try await self.closedCards(query) } }
        if query.kind == nil || query.kind == .pullRequest { pulls = { try await self.closedPulls(query) } }
        return try await readable(cards: cards, pulls: pulls)
    }

    private func closedCards(_ query: ReferenceQuery) async throws -> [WorkItem] {
        var filters = ["[System.AssignedTo] = @Me"]
        if !target.project.isEmpty { filters.append("[System.TeamProject] = @project") }
        if let number = query.number {
            filters.append("[System.Id] = \(number)")
        } else {
            filters.append("[System.State] IN (\(Self.closedStates.map { "'\($0)'" }.joined(separator: ", ")))")
            if !query.text.isEmpty { filters.append("[System.Title] CONTAINS '\(query.text.replacingOccurrences(of: "'", with: "''"))'") }
        }
        return try await items("SELECT [System.Id] FROM WorkItems WHERE \(filters.joined(separator: " AND ")) ORDER BY [System.ChangedDate] DESC",
                               limit: Self.closedLimit)
    }

    /// A API não filtra PRs por título: a busca sem texto traz os recentes, e o menu procura neles.
    private func closedPulls(_ query: ReferenceQuery) async throws -> [PullRequest] {
        if let number = query.number {
            do {
                return [pullRequest(try await get("git/pullrequests/\(number)", scope: .code), project: target.project)].compactMap { $0 }
            } catch WorkError.failed(let error) where error.code == "azure-not-found" {
                return []
            }
        }
        guard query.text.isEmpty else { return [] }
        // Lidos antes para as duas consultas não repetirem a leitura.
        _ = try await scopedProjects()
        async let completed = pullRequestsOfEveryProject(status: "completed", query: [])
        async let abandoned = pullRequestsOfEveryProject(status: "abandoned", query: [])
        return try await completed + abandoned
    }

    /// Cada leitura depende de um escopo do PAT: sem permissão numa delas, a outra ainda aparece.
    private func readable(cards: (@Sendable () async throws -> [WorkItem])?,
                          pulls: (@Sendable () async throws -> [PullRequest])?) async throws -> [RepositoryReference] {
        async let foundCards = Self.permitted(cards)
        async let foundPulls = Self.permitted(pulls)
        let results = [try await foundCards?.map { $0.map(self.reference) }, try await foundPulls?.map { $0.map(self.reference) }].compactMap { $0 }
        let found = results.compactMap { try? $0.get() }
        if found.isEmpty, case .failure(let denied)? = results.first { throw denied }
        return Array(found.joined())
    }

    private static func permitted<T: Sendable>(_ read: (@Sendable () async throws -> [T])?) async throws -> Result<[T], WorkError>? {
        guard let read else { return nil }
        do { return .success(try await read()) }
        catch let e as WorkError { if case .notPermitted = e { return .failure(e) } else { throw e } }
    }

    private func reference(_ item: WorkItem) -> RepositoryReference {
        RepositoryReference(kind: .workItem, number: item.number, title: item.title, repository: item.scope, state: item.isOpen ? .open : .closed,
                            url: item.url, updatedAt: item.updatedAt, source: descriptor.id, typeName: item.kind, stateName: item.state)
    }

    private func reference(_ pull: PullRequest) -> RepositoryReference {
        let state: RepositoryReference.State = switch pull.state {
        case .open: .open
        case .draft: .draft
        case .merged: .merged
        case .closed: .closed
        }
        return RepositoryReference(kind: .pullRequest, number: pull.number, title: pull.title, repository: pull.repository, state: state,
                                   url: pull.url, updatedAt: pull.updatedAt, source: descriptor.id)
    }
}
