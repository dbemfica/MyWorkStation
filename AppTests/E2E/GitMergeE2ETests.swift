import Testing
import Foundation
import Domain
import Adapters

extension SampleGit {
    nonisolated static let mergeFolder = "/Exemplo/.worktrees/git-merge"

    /// Pasta principal na main e o trabalho em `feat/git-merge`, aberta numa worktree.
    static func merging(_ change: (inout State) -> Void = { _ in }) -> SampleGit {
        SampleGit(files: []) {
            $0.branch = "main"
            $0.upstream = "origin/main"
            $0.ahead = 0
            $0.behind = 0
            $0.worktrees = [(root, "main"), (mergeFolder, "feat/git-merge"), ("/Exemplo/.worktrees/diff-scroll", "fix/diff-scroll"),
                            ("/Exemplo/.worktrees/teams", "feat/teams-connector")]
            $0.worktreeFiles = ["/Exemplo/.worktrees/diff-scroll": [File(path: "a", state: "??"), File(path: "b", state: "??")]]
            $0.commitsAhead = ["feat/git-merge": 3, "fix/diff-scroll": 1, "feat/teams-connector": 0, "main": 0]
            change(&$0)
        }
    }
}

/// É e2e porque depende do cartão, da folha e do botão estarem ligados ao mesmo merge. As regras estão em
/// `GitMergeIntoBranchTests`.
@MainActor
@Suite("Merge pela tela do Git", .serialized)
struct GitMergeE2ETests {
    @Test("o cartão abre a folha e o botão faz o merge na pasta da main")
    func mergeFromCard() async throws {
        let sample = SampleGit.merging()
        try await HeadlessApp.run(git: sample.port) { app in
            let git = app.model.git
            await git.setWorkspace(SampleGit.mergeFolder)
            try await app.press("Git")
            _ = try await app.wait("cartão") { app.button("Merge na main…") }
            try await app.press("Merge na main…")
            try await app.waitUntil("folha pronta") { app.button("Fazer merge na main")?.isEnabled == true }
            #expect(app.text(containing: "Sem conflitos com a main") != nil)
            try await app.press("Fazer merge na main")
            try await app.waitUntil("merge feito") { git.repository == SampleGit.root && git.screen.sheet == nil && git.busy.isEmpty }
            #expect(sample.actions == [["merge", "--no-ff", "-m", "Merge branch 'feat/git-merge'", "--", "refs/heads/feat/git-merge"]])
        }
    }
}
