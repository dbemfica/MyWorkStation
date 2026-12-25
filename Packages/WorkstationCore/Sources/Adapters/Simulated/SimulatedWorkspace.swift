import Foundation
import Application
import Domain

/// Pontos de restauração e Git simulados para os testes de interface e o modo simulado:
/// diff sintético fixo, worktrees e commits só em memória. Nenhum repositório é tocado.
public final class SimulatedWorkspace: WorkspaceCheckpointPort, SessionGitPort, @unchecked Sendable {
    public static let patch = """
    diff --git a/Exemplo.swift b/Exemplo.swift
    index 1111111..2222222 100644
    --- a/Exemplo.swift
    +++ b/Exemplo.swift
    @@ -1,3 +1,3 @@
     let nome = "exemplo"
    -let total = 1
    +let total = 2
     print(total)
    diff --git a/Notas.md b/Notas.md
    new file mode 100644
    index 0000000..3333333
    --- /dev/null
    +++ b/Notas.md
    @@ -0,0 +1 @@
    +Mudança simulada
    """

    private let lock = NSLock()
    private var counter = 0
    private var worktreeList: [GitWorktree] = []
    private var branches: [String: String] = [:]
    public private(set) var commits: [String] = []
    public private(set) var restores: [String] = []

    public init() {}

    public func checkpoint(at directory: String, ref: String) async throws -> String? {
        lock.withLock {
            counter += 1
            return "sim-ponto-\(counter)"
        }
    }
    public func diff(from: String, to: String?, at directory: String) async throws -> String { Self.patch }
    public func uncommittedDiff(at directory: String) async throws -> String { Self.patch }
    public func restore(_ commit: String, at directory: String, backupRef: String) async throws {
        lock.withLock { restores.append(commit) }
    }

    public func root(at directory: String) async throws -> String { directory }
    public func currentBranch(at directory: String) async throws -> String? { lock.withLock { branches[directory] ?? "main" } }
    public func defaultBranch(at directory: String) async throws -> String? { "main" }
    public func remoteURL(_ name: String, at directory: String) async throws -> String? { "git@github.com:exemplo/simulado.git" }
    public func addWorktree(_ path: String, branch: String, at directory: String) async throws {
        lock.withLock {
            worktreeList.append(GitWorktree(path: path, branch: branch))
            branches[path] = branch
        }
    }
    public func removeWorktree(_ path: String, at directory: String) async throws {
        lock.withLock { worktreeList.removeAll { $0.path == path } }
    }
    public func worktrees(at directory: String) async throws -> [GitWorktree] { lock.withLock { worktreeList } }
    public func commitAll(_ message: String, at directory: String) async throws { lock.withLock { commits.append(message) } }
    public func publish(remote: String, branch: String, at directory: String) async throws {}
}
