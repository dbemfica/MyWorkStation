import Foundation
import Application
import Domain

/// Pontos de restauração simulados: cada chamada devolve `commit-N` e registra a referência.
public final class FakeCheckpointPort: WorkspaceCheckpointPort, @unchecked Sendable {
    public struct DiffCall: Hashable, Sendable {
        public var from: String
        public var to: String?
        public init(from: String, to: String?) {
            self.from = from
            self.to = to
        }
    }
    private let lock = NSLock()
    private var counter = 0
    private var _refs: [String] = []
    private var _diffs: [DiffCall] = []
    private var _restores: [(commit: String, backupRef: String)] = []
    private var _uncommitted = 0
    public var isRepository = true
    public var failure: NormalizedError?
    public var patch = ""

    public init() {}

    public var refs: [String] { lock.withLock { _refs } }
    public var diffs: [DiffCall] { lock.withLock { _diffs } }
    public var restores: [(commit: String, backupRef: String)] { lock.withLock { _restores } }
    public var uncommittedCalls: Int { lock.withLock { _uncommitted } }

    public func checkpoint(at directory: String, ref: String) async throws -> String? {
        if let failure { throw failure }
        guard isRepository else { return nil }
        return lock.withLock {
            counter += 1
            _refs.append(ref)
            return "commit-\(counter)"
        }
    }

    public func diff(from: String, to: String?, at directory: String) async throws -> String {
        lock.withLock { _diffs.append(DiffCall(from: from, to: to)) }
        return patch
    }

    public func uncommittedDiff(at directory: String) async throws -> String {
        lock.withLock { _uncommitted += 1 }
        return patch
    }

    public func restore(_ commit: String, at directory: String, backupRef: String) async throws {
        lock.withLock { _restores.append((commit, backupRef)) }
    }
}

/// Git da sessão simulado: registra worktrees, commits e envios sem tocar em repositório nenhum.
public final class FakeSessionGit: SessionGitPort, @unchecked Sendable {
    public struct Added: Hashable, Sendable {
        public var path: String
        public var branch: String
        public var repository: String
    }
    public struct Commit: Hashable, Sendable {
        public var message: String
        public var directory: String
        public init(message: String, directory: String) {
            self.message = message
            self.directory = directory
        }
    }
    private let lock = NSLock()
    private var _added: [Added] = []
    private var _removed: [String] = []
    private var _commits: [Commit] = []
    private var _published: [String] = []
    public var listed: [GitWorktree] = []
    public var branch: String? = "main"
    public var remote: String? = "git@github.com:acme/api.git"
    public var defaultBranchName: String? = "main"

    public init() {}

    public var added: [Added] { lock.withLock { _added } }
    public var removed: [String] { lock.withLock { _removed } }
    public var commits: [Commit] { lock.withLock { _commits } }
    public var published: [String] { lock.withLock { _published } }

    public func root(at directory: String) async throws -> String {
        directory.hasPrefix("/repo") ? "/repo" : directory
    }
    public func currentBranch(at directory: String) async throws -> String? { branch }
    public func defaultBranch(at directory: String) async throws -> String? { defaultBranchName }
    public func remoteURL(_ name: String, at directory: String) async throws -> String? { remote }
    public func addWorktree(_ path: String, branch: String, at directory: String) async throws {
        lock.withLock { _added.append(Added(path: path, branch: branch, repository: directory)) }
    }
    public func removeWorktree(_ path: String, at directory: String) async throws {
        lock.withLock { _removed.append(path) }
    }
    public func worktrees(at directory: String) async throws -> [GitWorktree] { listed }
    public func commitAll(_ message: String, at directory: String) async throws {
        lock.withLock { _commits.append(Commit(message: message, directory: directory)) }
    }
    public func publish(remote: String, branch: String, at directory: String) async throws {
        lock.withLock { _published.append("\(remote)/\(branch)") }
    }
}

/// Pull requests simulados: criar devolve o número 42.
public final class FakePullRequests: PullRequestsPort, @unchecked Sendable {
    private let lock = NSLock()
    private var _created: [PullRequestDraft] = []
    public var current: PullRequest?

    public init() {}

    public var created: [PullRequestDraft] { lock.withLock { _created } }

    public func listPullRequests(repository: String?) async throws -> [PullRequest] { [] }
    public func createPullRequest(_ draft: PullRequestDraft) async throws -> PullRequest {
        lock.withLock { _created.append(draft) }
        return PullRequest(number: 42, title: draft.title, repository: draft.repository, sourceBranch: draft.sourceBranch,
                           targetBranch: draft.targetBranch, state: draft.isDraft ? .draft : .open)
    }
    public func review(_ pr: PullRequest, action: ReviewAction, body: String) async throws {}
    public func merge(_ pr: PullRequest, method: MergeMethod) async throws {}
    public func pullRequest(repository: String, number: Int) async throws -> PullRequest? { current }
}
