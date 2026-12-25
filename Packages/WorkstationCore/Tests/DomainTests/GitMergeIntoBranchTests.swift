import Testing
import Domain

/// Regras do merge de uma branch em outra: destino, pasta em que roda, bloqueios, avisos e limpeza.
@Suite("Merge na branch principal: regras")
struct GitMergeIntoBranchTests {
    private let main = GitWorktree(path: "/r", branch: "main")
    private let feature = GitWorktree(path: "/w/feat", branch: "feat")

    private func review(_ worktrees: [GitWorktree], source: String = "feat", destination: String = "main", commits: Int = 2,
                        folder: GitMergeReview.Folder = .init(), pendingInSource: Int = 0, sessionUsesSource: Bool = false,
                        forecast: GitMergeForecast = .clean) throws -> GitMergeReview {
        let plan = try #require(GitMergePlan(source: source, destination: destination, worktrees: worktrees))
        return GitMergeReview(plan: plan, preview: GitMergePreview(commitCount: commits, commits: [], totals: [:], forecast: forecast),
                              folder: folder, pendingInSource: pendingInSource, sessionUsesSource: sessionUsesSource, defaultBranch: "main")
    }

    @Test("o destino é a branch padrão; sem ela local, main e depois master", arguments: [
        ("develop", ["main", "develop"], "develop"), ("develop", ["main", "feat"], "main"),
        (nil, ["master", "feat"], "master"), (nil, ["feat"], nil),
    ] as [(String?, [String], String?)])
    func destination(standard: String?, branches: [String], expected: String?) {
        #expect(GitMergePlan.destination(default: standard, among: branches) == expected)
    }

    @Test("roda na worktree que já tem o destino, sem trocar de branch")
    func runsWhereDestinationIs() throws {
        let plan = try #require(GitMergePlan(source: "feat", destination: "main", worktrees: [main, feature]))
        #expect(plan.folder == "/r")
        #expect(!plan.switchesBranch)
        #expect(plan.sourceFolder == "/w/feat")
    }

    @Test("sem worktree com o destino, a pasta principal troca para ele")
    func switchesPrincipal() throws {
        let plan = try #require(GitMergePlan(source: "feat", destination: "main", worktrees: [GitWorktree(path: "/r", branch: "outra"), feature]))
        #expect(plan.folder == "/r")
        #expect(plan.switchesBranch)
        #expect(plan.folderBranch == "outra")
    }

    @Test("alterações na pasta do merge bloqueiam; na outra worktree só avisam")
    func uncommitted() throws {
        #expect(try review([main, feature], folder: .init(changes: 3)).block == .uncommitted(3))
        let other = try review([main, feature], pendingInSource: 4)
        #expect(other.block == nil)
        #expect(other.canMerge)
        #expect(other.pendingInSource == 4)
    }

    @Test("mesma branch, nada a levar, agente e operação em andamento bloqueiam")
    func blocks() throws {
        #expect(try review([main], source: "main").block == .sameBranch)
        #expect(try review([main, feature], commits: 0).block == .nothingToMerge)
        #expect(try review([main, feature], folder: .init(isAgentWorking: true)).block == .agentWorking)
        #expect(try review([main, feature], folder: .init(operation: .rebase)).block == .operation(.rebase))
    }

    @Test("conflitos previstos ou prévia indisponível não bloqueiam")
    func forecastDoesNotBlock() throws {
        #expect(try review([main, feature], forecast: .conflicts(["a"])).canMerge)
        #expect(try review([main, feature], forecast: .unknown).canMerge)
    }

    @Test("a limpeza remove a worktree só quando nada se perde")
    func cleanup() throws {
        #expect(try review([main, feature]).cleanup == .worktreeAndBranch("/w/feat"))
        #expect(try review([main, feature], pendingInSource: 1).cleanup == .blockedByChanges)
        #expect(try review([main, feature], sessionUsesSource: true).cleanup == .blockedBySession)
        #expect(try review([GitWorktree(path: "/r", branch: "feat")]).cleanup == .branch)
        #expect(try review([main]).cleanup == .branch)
    }

    @Test("a branch padrão e a que continua aberta na pasta principal não são oferecidas para exclusão")
    func cleanupNeverOffered() throws {
        #expect(try review([main, feature], source: "main", destination: "feat").cleanup == nil)
        #expect(try review([feature, main]).cleanup == nil)
    }

    @Test("a prévia soma arquivos e linhas")
    func totals() {
        let preview = GitMergePreview(commitCount: 1, commits: [], totals: ["a": GitLineTotals(added: 2, removed: 1), "b": GitLineTotals(added: 3, removed: 0)], forecast: .clean)
        #expect(preview.fileCount == 2)
        #expect(preview.sum == GitLineTotals(added: 5, removed: 1))
    }
}
