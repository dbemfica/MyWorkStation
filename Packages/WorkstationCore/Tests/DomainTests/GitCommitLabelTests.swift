import Testing
import Domain

@Suite("Etiquetas e grafo de commits")
struct GitCommitLabelTests {
    private func commit(_ id: String, _ parents: [String] = [], _ references: String = "") -> GitCommit {
        GitCommit(id: id, parents: parents, references: references, subject: "")
    }

    @Test("separa HEAD, branch, remota e tag pelos nomes completos")
    func labels() {
        let labels = commit("a", [], "HEAD -> refs/heads/feat/x, tag: refs/tags/v1, refs/remotes/origin/main, refs/heads/main").labels
        #expect(labels == [
            GitCommitLabel(name: "HEAD", kind: .head), GitCommitLabel(name: "feat/x", kind: .branch),
            GitCommitLabel(name: "v1", kind: .tag), GitCommitLabel(name: "origin/main", kind: .remote),
            GitCommitLabel(name: "main", kind: .branch),
        ])
    }

    @Test("HEAD destacado aparece; atalho do remoto, stash e pontos de restauração ficam de fora")
    func hiddenLabels() {
        #expect(commit("a", [], "HEAD, refs/remotes/origin/HEAD, refs/stash, refs/myworkstation/checkpoints/1").labels
                == [GitCommitLabel(name: "HEAD", kind: .head)])
        #expect(commit("a").labels.isEmpty)
    }

    @Test("a ponta de uma branch não tem linha acima; quem tem filho tem")
    func tips() {
        let graph = GitHistoryGraph(commits: [commit("m", ["a", "b"]), commit("t", ["a"]), commit("b", ["a"]), commit("a")])
        #expect(graph.rows.map(\.hasChild) == [false, false, true, true])
    }
}
