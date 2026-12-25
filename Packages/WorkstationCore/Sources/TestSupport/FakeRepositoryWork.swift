import Foundation
import Domain
import Application

/// Repositório fictício em memória. `gate` segura a leitura das issues de um repositório até `open(_:)`.
public final class FakeRepositoryWork: RepositoryWorkPort, RepositoriesPort, @unchecked Sendable {
    private let lock = NSLock()
    private var _issues: [String: [RepositoryIssue]] = [:]
    private var _pulls: [String: [RepositoryPullRequest]] = [:]
    private var _failure: WorkError?
    private var _writes: [String] = []
    private var gates: [String: [CheckedContinuation<Void, Never>]] = [:]
    private var gated: Set<String> = []
    public var repositories: [Repository] = [Repository(scope: "exemplo/app", name: "app"), Repository(scope: "exemplo/docs", name: "docs")]
    public var labels = [IssueLabel(name: "bug"), IssueLabel(name: "api")]
    public var diff = ""

    public init() {}

    public var writes: [String] { lock.withLock { _writes } }
    public var failure: WorkError? {
        get { lock.withLock { _failure } }
        set { lock.withLock { _failure = newValue } }
    }
    public func set(_ issues: [RepositoryIssue], _ pulls: [RepositoryPullRequest] = [], in repository: String) {
        lock.withLock { _issues[repository] = issues; _pulls[repository] = pulls }
    }
    public func hold(_ repository: String) { lock.withLock { _ = gated.insert(repository) } }
    public func isWaiting(_ repository: String) -> Bool { lock.withLock { !(gates[repository] ?? []).isEmpty } }
    public func open(_ repository: String) {
        let waiting = lock.withLock { gated.remove(repository); return gates.removeValue(forKey: repository) ?? [] }
        waiting.forEach { $0.resume() }
    }

    private func check() throws { if let failure { throw failure } }
    private func write(_ text: String) throws {
        try check()
        lock.withLock { _writes.append(text) }
    }

    public func listRepositories() async throws -> [Repository] { try check(); return repositories }
    public func listBranches(repository: String) async throws -> [String] { ["main"] }

    public func listIssues(repository: String) async throws -> IssueListing {
        await withCheckedContinuation { c in
            let wait = lock.withLock { () -> Bool in
                guard gated.contains(repository) else { return false }
                gates[repository, default: []].append(c)
                return true
            }
            if !wait { c.resume() }
        }
        try check()
        return IssueListing(issues: lock.withLock { _issues[repository] ?? [] })
    }
    public func issue(repository: String, number: Int) async throws -> RepositoryIssue {
        try check()
        guard var issue = lock.withLock({ _issues[repository]?.first { $0.number == number } }) else {
            throw WorkError.failed(NormalizedError(code: "not-found", message: "Não encontrado."))
        }
        issue.body = issue.body ?? "Corpo \(number)"
        return issue
    }
    public func listLabels(repository: String) async throws -> [IssueLabel] { try check(); return labels }
    public func createIssue(_ draft: IssueDraft) async throws -> Int {
        try write("create:\(draft.title):\(draft.labels.joined(separator: ","))")
        return 99
    }
    public func updateIssue(_ original: RepositoryIssue, _ edit: IssueEdit) async throws { try write("update:\(original.number):\(edit.title)") }
    public func deleteIssue(repository: String, number: Int) async throws { try write("delete:\(number)") }
    public func listRepositoryPullRequests(repository: String) async throws -> PullRequestListing {
        try check()
        return PullRequestListing(items: lock.withLock { _pulls[repository] ?? [] })
    }
    public func pullRequestDetail(repository: String, number: Int) async throws -> PullRequestDetail {
        try check()
        return PullRequestDetail(item: RepositoryPullRequest(pullRequest: PullRequest(number: number, title: "PR", repository: repository)), body: "Texto")
    }
    public func pullRequestDiff(repository: String, number: Int) async throws -> String { try check(); return diff }
}
