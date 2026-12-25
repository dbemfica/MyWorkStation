/// O que o Git espera do merge, sem executá-lo.
public enum GitMergeForecast: Hashable, Sendable {
    case clean, conflicts([String])
    /// O Git não conseguiu simular o merge.
    case unknown
}

/// O que a origem leva para o destino.
public struct GitMergePreview: Hashable, Sendable {
    public let commitCount: Int
    /// Commits mais recentes; `commitCount` tem o total.
    public let commits: [GitRevision]
    public let fileCount: Int
    public let sum: GitLineTotals
    public let forecast: GitMergeForecast

    /// `totals` traz todos os arquivos do merge; binários vêm com zero linhas.
    public init(commitCount: Int, commits: [GitRevision], totals: [String: GitLineTotals], forecast: GitMergeForecast) {
        self.commitCount = commitCount
        self.commits = commits
        self.forecast = forecast
        fileCount = totals.count
        sum = GitLineTotals(added: totals.values.reduce(0) { $0 + $1.added }, removed: totals.values.reduce(0) { $0 + $1.removed })
    }
}

/// Onde o merge de uma branch em outra acontece.
public struct GitMergePlan: Hashable, Sendable {
    public let source: String
    public let destination: String
    /// Pasta em que o merge roda.
    public let folder: String
    /// Branch aberta nessa pasta antes do merge; `nil` com o HEAD destacado.
    public let folderBranch: String?
    /// Pasta em que a origem está aberta, se houver.
    public let sourceFolder: String?
    /// A origem está numa worktree criada à parte, que pode ser removida.
    public let isSourceLinked: Bool

    public var switchesBranch: Bool { folderBranch != destination }
    public var runsInSourceFolder: Bool { folder == sourceFolder }

    /// `worktrees` na ordem do Git: a primeira é a pasta principal.
    public init?(source: String, destination: String, worktrees: [GitWorktree]) {
        guard let principal = worktrees.first else { return nil }
        let target = worktrees.first { $0.branch == destination } ?? principal
        let origin = worktrees.first { $0.branch == source }
        self.source = source
        self.destination = destination
        folder = target.path
        folderBranch = target.branch
        sourceFolder = origin?.path
        isSourceLinked = origin.map { $0.path != principal.path } ?? false
    }

    /// Branch que recebe o trabalho quando a pessoa não escolhe outra.
    public static func destination(default standard: String?, among branches: [String]) -> String? {
        ([standard].compactMap { $0 } + ["main", "master"]).first(where: branches.contains)
    }
}

public enum GitMergeBlock: Hashable, Sendable {
    case sameBranch, nothingToMerge, agentWorking
    case operation(GitOperation)
    case uncommitted(Int)
}

/// O que pode sair depois do merge.
public enum GitMergeCleanup: Hashable, Sendable {
    case worktreeAndBranch(String), branch
    case blockedByChanges, blockedBySession
}

/// Tudo que a folha de merge mostra, lido de uma vez.
public struct GitMergeReview: Hashable, Sendable {
    /// Situação da pasta em que o merge roda.
    public struct Folder: Hashable, Sendable {
        public let changes: Int
        public let operation: GitOperation?
        public let isAgentWorking: Bool

        /// `changes` não conta arquivos não rastreados: o próprio Git recusa sobrescrevê-los.
        public init(changes: Int = 0, operation: GitOperation? = nil, isAgentWorking: Bool = false) {
            self.changes = changes
            self.operation = operation
            self.isAgentWorking = isAgentWorking
        }
    }

    public let plan: GitMergePlan
    public let preview: GitMergePreview
    public let block: GitMergeBlock?
    /// Arquivos da origem que não estão em commit e por isso não vão no merge.
    public let pendingInSource: Int
    /// `nil` quando a branch precisa continuar.
    public let cleanup: GitMergeCleanup?

    public var canMerge: Bool { block == nil }

    public init(plan: GitMergePlan, preview: GitMergePreview, folder: Folder, pendingInSource: Int, sessionUsesSource: Bool,
                defaultBranch: String?) {
        self.plan = plan
        self.preview = preview
        self.pendingInSource = pendingInSource
        block = if plan.source == plan.destination { .sameBranch }
            else if preview.commitCount == 0 { .nothingToMerge }
            else if folder.isAgentWorking { .agentWorking }
            else if let operation = folder.operation { .operation(operation) }
            else if folder.changes > 0 { .uncommitted(folder.changes) }
            else { nil }
        cleanup = if plan.source == defaultBranch { nil }
            else if let path = plan.sourceFolder, plan.isSourceLinked, !plan.runsInSourceFolder {
                pendingInSource > 0 ? .blockedByChanges : sessionUsesSource ? .blockedBySession : .worktreeAndBranch(path)
            }
            // Aberta na pasta principal enquanto o merge roda em outra: o Git não a exclui.
            else if plan.sourceFolder != nil, !plan.runsInSourceFolder { nil }
            else { .branch }
    }
}
