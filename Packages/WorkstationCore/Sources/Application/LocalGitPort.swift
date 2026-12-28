import Foundation
import Domain

public protocol LocalGitPort: Sendable {
    func initialize(at directory: String) async throws
    func clone(_ remote: String, into directory: String) async throws
    func discover(in directory: String) async throws -> [String]
    func root(at directory: String) async throws -> String
    func status(at directory: String) async throws -> GitStatus
    /// Consulta periódica: não disputa a trava do índice com quem usa o repositório.
    func backgroundStatus(at directory: String) async throws -> GitStatus
    /// Linhas acrescentadas e removidas por alteração. Arquivos não rastreados e binários ficam de fora.
    func lineTotals(at directory: String) async throws -> [GitChange.ID: GitLineTotals]
    /// Último commit da branch; `nil` num repositório sem commits.
    func head(at directory: String) async throws -> GitHead?
    func lastFetch(at directory: String) async -> Date?
    func lineEnding(of path: String, at directory: String) async throws -> GitLineEnding?
    func diff(_ change: GitChange, ignoringWhitespace: Bool, at directory: String) async throws -> String
    func applyHunk(_ index: Int, lines: Set<Int>, from patch: String, change: GitChange, at directory: String) async throws
    /// Desfaz o bloco, ou só as linhas escolhidas, no arquivo local.
    func revertHunk(_ index: Int, lines: Set<Int>, from patch: String, change: GitChange, at directory: String) async throws
    /// Grava no arquivo local o texto novo dos blocos editados, sem tocar no índice.
    func edit(_ change: GitChange, hunks: [Int: String], from patch: String, at directory: String) async throws
    func updatePreparation(_ changes: [GitChange], group: GitChangeGroup, at directory: String) async throws
    func stashes(at directory: String) async throws -> [GitStash]
    /// Data de cada stash, pelo commit dele.
    func stashDates(at directory: String) async throws -> [String: Date]
    func stashDiff(_ stash: GitStash, at directory: String) async throws -> String
    func updateStash(_ action: GitStashAction, at directory: String) async throws
    func worktrees(at directory: String) async throws -> [GitWorktree]
    func addWorktree(_ path: String, branch: String, at directory: String) async throws
    func removeWorktree(_ path: String, at directory: String) async throws
    func operation(at directory: String) async throws -> GitOperation?
    func finish(_ operation: GitOperation, abort: Bool, at directory: String) async throws
    func conflict(_ change: GitChange, at directory: String) async throws -> GitConflict
    /// `nil` resolve removendo o arquivo.
    func resolve(_ change: GitChange, original: String?, with result: String?, at directory: String) async throws
    func references(at directory: String) async throws -> [GitReference]
    func defaultBranch(at directory: String) async throws -> String?
    /// Commits de cada branch local que ainda não estão em `base`.
    func commitsAhead(of base: String, at directory: String) async throws -> [String: Int]
    /// Simula o merge, sem mudar arquivos nem branches.
    func mergePreview(source: String, into destination: String, at directory: String) async throws -> GitMergePreview
    func updateReference(_ action: GitReferenceAction, at directory: String) async throws
    /// Commits do grafo: todas as branches, remotas e tags, ou só a branch atual.
    func log(allBranches: Bool, at directory: String) async throws -> [GitRevision]
    func commitDetails(_ commit: GitCommit, at directory: String) async throws -> GitCommitDetails
    /// Commits que mudaram o arquivo, seguindo trocas de nome.
    func revisions(of path: String, at directory: String) async throws -> [GitRevision]
    func commitDiff(_ commit: GitCommit, file: GitHistoryFile?, at directory: String) async throws -> String
    func compare(_ reference: GitReference, at directory: String) async throws -> String
    func blame(_ change: GitChange, at directory: String) async throws -> GitBlame
    func remotes(at directory: String) async throws -> [String]
    func remoteRevision(remote: String, branch: String, at directory: String) async throws -> String
    func updateRemote(_ action: GitRemoteAction, at directory: String) async throws
    func synchronize(at directory: String) async throws
    func recover(_ action: GitRecovery, at directory: String) async throws
    func commit(_ message: String, at directory: String) async throws
}
