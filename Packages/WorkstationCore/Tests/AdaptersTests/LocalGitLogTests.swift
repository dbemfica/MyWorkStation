import Foundation
import Testing
import Domain
@testable import Adapters

/// Grafo e página do commit, com executor simulado.
@Suite("Git local: grafo e commits")
struct LocalGitLogTests {
    private func git(_ rules: [([String], CommandResult)] = [], metadata: GitMetadataFiles = GitMetadataFiles()) -> (LocalGit, ScriptedGitRunner) {
        let runner = ScriptedGitRunner(rules)
        return (LocalGit(runner: runner, metadata: metadata), runner)
    }

    private func ok(_ text: String) -> CommandResult { ScriptedGitRunner.ok(text) }
    private func commands(_ runner: ScriptedGitRunner) async -> [[String]] {
        await runner.calls.map { $0.arguments.filter { $0 != "--literal-pathspecs" } }
    }

    private let merge = GitCommit(id: "ccc", parents: ["aaa", "bbb"], references: "", subject: "merge")
    private let first = GitCommit(id: "aaa", parents: [], references: "", subject: "primeiro")

    @Test("o grafo lê branches, remotas, tags e HEAD, sem as referências internas do app")
    func allBranches() async throws {
        let (git, runner) = git([(["log"], ok("ccc\u{0}aaa bbb\u{0}HEAD -> refs/heads/main\u{0}Ana\u{0}1700000000\u{0}merge\u{0}aaa\u{0}\u{0}\u{0}Bia\u{0}1600000000\u{0}primeiro\u{0}"))])
        let log = try await git.log(allBranches: true, at: "/r")
        #expect(log.map(\.id) == ["ccc", "aaa"])
        #expect(log[0].commit.parents == ["aaa", "bbb"])
        #expect(log[0].author == "Ana")
        #expect(log[1].date == Date(timeIntervalSince1970: 1_600_000_000))
        #expect(log.allSatisfy { $0.file == nil })
        let command = try #require(await commands(runner).first)
        #expect(command.starts(with: ["log", "--branches", "--remotes", "--tags", "HEAD"]))
        #expect(!command.contains("--all"))
        #expect(command.contains("--decorate=full"))
    }

    @Test("só a branch atual lê a partir do HEAD")
    func currentBranch() async throws {
        let (git, runner) = git([(["log"], ok(""))])
        #expect(try await git.log(allBranches: false, at: "/r").isEmpty)
        #expect(await commands(runner).first?.starts(with: ["log", "HEAD", "--topo-order"]) == true)
    }

    @Test("repositório sem nenhum commit mostra a lista vazia, não um erro")
    func unborn() async throws {
        let (git, _) = git([(["log", "HEAD"], ScriptedGitRunner.fail(128, "fatal: bad revision 'HEAD'")),
                            (["rev-parse", "--verify"], ScriptedGitRunner.fail(1))])
        #expect(try await git.log(allBranches: false, at: "/r").isEmpty)
        let (broken, _) = self.git([(["log"], ScriptedGitRunner.fail(128, "fatal"))])
        await #expect(throws: LocalGitError.self) { try await broken.log(allBranches: false, at: "/r") }
    }

    @Test("a página do commit traz descrição, arquivos e totais em relação ao primeiro pai")
    func details() async throws {
        let (git, _) = git([
            (["show", "-s"], ok("corpo\n\nmais\n\n")),
            (["diff", "--name-status", "-z", "-M", "--end-of-options", "aaa", "ccc"], ok("M\u{0}A.swift\u{0}R095\u{0}velho\u{0}novo\u{0}A\u{0}logo.png\u{0}")),
            (["diff", "--numstat", "-z", "-M", "--end-of-options", "aaa", "ccc"], ok("8\t2\tA.swift\u{0}1\t1\t\u{0}velho\u{0}novo\u{0}-\t-\tlogo.png\u{0}")),
        ])
        let details = try await git.commitDetails(merge, at: "/r")
        #expect(details.body == "corpo\n\nmais")
        #expect(details.files.map(\.path) == ["A.swift", "novo", "logo.png"])
        #expect(details.totals["novo"] == GitLineTotals(added: 1, removed: 1))
        #expect(details.totals["logo.png"] == nil)
        #expect(details.sum == GitLineTotals(added: 9, removed: 3))
    }

    @Test("o primeiro commit do repositório também tem totais")
    func rootDetails() async throws {
        let (git, runner) = git([(["diff-tree", "--root", "--no-commit-id", "-r", "--numstat"], ok("4\t0\ta\u{0}"))])
        #expect(try await git.commitDetails(first, at: "/r").totals["a"] == GitLineTotals(added: 4, removed: 0))
        #expect(await commands(runner).contains { $0.contains("diff-tree") && $0.contains("--name-status") })
    }

    @Test("cherry-pick e reversão de um merge usam o primeiro pai, como a página mostra")
    func mergeParent() async throws {
        let (git, runner) = git()
        try await git.updateReference(.cherryPick(merge), at: "/r")
        try await git.recover(.revert(merge), at: "/r")
        try await git.updateReference(.cherryPick(first), at: "/r")
        try await git.recover(.revert(first), at: "/r")
        #expect(await commands(runner) == [["cherry-pick", "-m", "1", "--", "ccc"], ["revert", "--no-edit", "-m", "1", "--", "ccc"],
                                           ["cherry-pick", "--", "aaa"], ["revert", "--no-edit", "--", "aaa"]])
    }

    @Test("uma reversão parada em conflito é uma operação em andamento, com continuar e abortar")
    func revertInProgress() async throws {
        let (git, runner) = git(metadata: GitMetadataFiles(
            exists: { ["/r/.git", "/r/.git/HEAD", "/r/.git/REVERT_HEAD"].contains($0) }, read: { _ in nil }, modified: { _ in nil }))
        #expect(try await git.operation(at: "/r") == .revert)
        try await git.finish(.revert, abort: true, at: "/r")
        #expect(await commands(runner).last == ["-c", "core.editor=true", "revert", "--abort"])
    }
}
