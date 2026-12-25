import Testing
import Foundation
import Domain
import Adapters

/// Merge da branch ou worktree atual em outra, com um repositório em memória.
@MainActor
@Suite("Git: merge na branch principal")
struct GitMergeIntoBranchTests {
    private let root = SampleGit.root
    private nonisolated static let linked = "/Exemplo/worktrees/merge"
    private nonisolated static let source = "feat/merge"
    private final class Notices { var items: [(text: String, tone: Tone)] = [] }

    /// A pasta principal na main e a origem em outra worktree.
    private func linkedSample(_ change: (inout SampleGit.State) -> Void = { _ in }) -> SampleGit {
        SampleGit(files: []) {
            $0.branch = "main"
            $0.upstream = "origin/main"
            $0.worktrees = [(SampleGit.root, "main"), (Self.linked, Self.source)]
            $0.commitsAhead = [Self.source: 3, "main": 0]
            change(&$0)
        }
    }

    /// A origem aberta na própria pasta principal.
    private func sameFolderSample(_ change: (inout SampleGit.State) -> Void = { _ in }) -> SampleGit {
        linkedSample {
            $0.branch = Self.source
            $0.worktrees = [(SampleGit.root, Self.source)]
            change(&$0)
        }
    }

    private func opened(_ sample: SampleGit, at folder: String = SampleGit.root) async -> (GitController, Notices) {
        let git = GitController(git: LocalGit(runner: sample))
        let notices = Notices()
        git.notify = { notices.items.append(($0, $1)) }
        await git.setWorkspace(folder)
        await git.showDiff()
        return (git, notices)
    }

    private func review(_ git: GitController) async throws -> GitMergeReview {
        try await git.reviewMerge(Self.source, into: "main", at: try #require(git.repository))
    }

    private static let merge = ["merge", "--no-ff", "-m", "Merge branch 'feat/merge'", "--", "refs/heads/feat/merge"]

    @Test("a oferta aparece com commits fora da main e some na própria main")
    func offer() async {
        let (git, _) = await opened(linkedSample(), at: Self.linked)
        #expect(git.mergeOffer(at: Self.linked) == GitMergeOffer(source: Self.source, destination: "main", commits: 3))
        let (principal, _) = await opened(linkedSample())
        #expect(principal.mergeOffer(at: root) == nil)
        let (merged, _) = await opened(linkedSample { $0.commitsAhead = [Self.source: 0] }, at: Self.linked)
        #expect(merged.mergeOffer(at: Self.linked) == nil)
    }

    @Test("da worktree, o merge roda na pasta da main e a tela vai para ela")
    func fromWorktree() async throws {
        let sample = linkedSample()
        let (git, notices) = await opened(sample, at: Self.linked)
        #expect(await git.merge(try await review(git)) == .merged)
        #expect(sample.actions == [Self.merge])
        #expect(git.repository == root)
        #expect(git.error == nil)
        #expect(notices.items.last?.text == "feat/merge mesclada na main.")
        #expect(git.busy.isEmpty)
    }

    @Test("na mesma pasta, troca para a main, mescla e fica nela")
    func sameFolder() async throws {
        let sample = sameFolderSample()
        let (git, _) = await opened(sample)
        #expect(await git.merge(try await review(git)) == .merged)
        #expect(sample.actions == [["switch", "--", "main"], Self.merge])
        #expect(git.statuses[root]?.branch == "main")
    }

    @Test("o que mudou depois da prévia impede o merge até a pessoa revisar")
    func staleReview() async throws {
        let sample = linkedSample()
        let (git, _) = await opened(sample, at: Self.linked)
        let old = try await review(git)
        sample.update { $0.commitsAhead[Self.source] = 4 }
        #expect(await git.merge(old) == .stale)
        #expect(sample.actions.isEmpty)
    }

    @Test("pasta da main com alterações ou com agente trabalhando não é tocada")
    func blocked() async throws {
        let sample = linkedSample { $0.files = [SampleGit.files[3]] }
        let (git, _) = await opened(sample, at: Self.linked)
        let dirty = try await review(git)
        #expect(dirty.block == .uncommitted(1))
        #expect(await git.merge(dirty) == .stale)
        sample.update { $0.files = [] }
        git.isCheckoutBusy = { $0 == SampleGit.root }
        let busy = try await review(git)
        #expect(busy.block == .agentWorking)
        #expect(await git.merge(busy) == .stale)
        #expect(sample.actions.isEmpty)
    }

    @Test("arquivo não rastreado na pasta do merge avisa, sem bloquear")
    func untracked() async throws {
        let (git, _) = await opened(sameFolderSample { $0.files = [SampleGit.File(path: "novo", state: "??")] })
        let review = try await review(git)
        #expect(review.canMerge)
        #expect(review.pendingInSource == 1)
    }

    @Test("conflito abre o arquivo na pasta da main e adia envio e limpeza")
    func conflict() async throws {
        let sample = linkedSample { $0.mergeConflict = "App/A.swift" }
        let (git, notices) = await opened(sample, at: Self.linked)
        let review = try await review(git)
        #expect(review.preview.forecast == .conflicts(["App/A.swift"]))
        #expect(await git.merge(review, pushing: true, cleaning: true) == .conflicts)
        #expect(sample.actions == [Self.merge])
        #expect(git.repository == root)
        #expect(git.activeOperation == .merge)
        #expect(git.selectedChange?.path == "App/A.swift")
        #expect(git.error == nil)
        #expect(notices.items.last?.tone == .warning)
    }

    @Test("falha sem conflito devolve a pasta para a branch em que estava")
    func failureRestoresBranch() async throws {
        let sample = sameFolderSample { $0.failures["merge"] = "fatal: qualquer" }
        let (git, _) = await opened(sample)
        #expect(await git.merge(try await review(git)) == .failed)
        #expect(sample.actions.last == ["switch", "--", "feat/merge"])
        #expect(git.error != nil)
    }

    @Test("envio, worktree e branch saem depois do merge, nesta ordem")
    func pushAndClean() async throws {
        let sample = linkedSample()
        let (git, _) = await opened(sample, at: Self.linked)
        #expect(await git.merge(try await review(git), pushing: true, cleaning: true) == .merged)
        #expect(sample.actions == [Self.merge, ["push"], ["worktree", "remove", "--", Self.linked], ["branch", "-d", "--", Self.source]])
        #expect(!git.roots.contains(Self.linked))
        #expect(git.repository == root)
    }

    @Test("falha no envio diz que o merge foi feito e não apaga nada")
    func pushFailure() async throws {
        let sample = linkedSample { $0.failures["push"] = "Could not resolve host" }
        let (git, _) = await opened(sample, at: Self.linked)
        #expect(await git.merge(try await review(git), pushing: true, cleaning: true) == .merged)
        #expect(sample.actions == [Self.merge, ["push"]])
        #expect(git.error?.contains("foi mesclada na main") == true)
        #expect(git.error?.contains("envio") == true)
    }

    @Test("worktree usada por uma sessão do app não é oferecida para remoção")
    func sessionKeepsWorktree() async throws {
        let sample = linkedSample()
        let (git, _) = await opened(sample, at: Self.linked)
        git.isUsedBySession = { $0 == Self.linked }
        let review = try await review(git)
        #expect(review.cleanup == .blockedBySession)
        #expect(await git.merge(review, cleaning: true) == .merged)
        #expect(sample.actions == [Self.merge])
    }

    @Test("a lista de worktrees traz o que falta na main e o que está sem commit")
    func worktrees() async throws {
        let (git, _) = await opened(linkedSample { $0.worktreeFiles = [Self.linked: [SampleGit.File(path: "novo", state: "??")]] })
        let entries = try await git.worktreeEntries(at: root)
        #expect(entries.map(\.commits) == [0, 3])
        #expect(entries.map(\.pending) == [0, 1])
        #expect(entries.map(\.destination) == ["main", "main"])
    }
}
