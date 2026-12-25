import Foundation
import Testing
import Domain
@testable import Adapters

/// Prévia e execução do merge em outra branch, com executor simulado.
@Suite("Git local: merge em outra branch")
struct LocalGitMergePreviewTests {
    private static let log = "abcdef1\u{0}p1\u{0}\u{0}Ana\u{0}100\u{0}feat: um\u{0}"

    private func git(tree: CommandResult) -> (LocalGit, ScriptedGitRunner) {
        let runner = ScriptedGitRunner([
            (["rev-list", "--count"], ScriptedGitRunner.ok("12\n")), (["log"], ScriptedGitRunner.ok(Self.log)),
            (["diff", "--numstat"], ScriptedGitRunner.ok("3\t1\tA.swift\u{0}-\t-\tlogo.png\u{0}1\t1\t\u{0}velho\u{0}novo\u{0}")),
            (["merge-tree"], tree),
        ])
        return (LocalGit(runner: runner), runner)
    }

    @Test("lê total, commits, linhas e conta os binários como arquivos")
    func clean() async throws {
        let (git, runner) = git(tree: ScriptedGitRunner.ok("0a1b\u{0}"))
        let preview = try await git.mergePreview(source: "feat", into: "main", at: "/r")
        #expect(preview.commitCount == 12)
        #expect(preview.commits.map(\.commit.subject) == ["feat: um"])
        #expect(preview.fileCount == 3)
        #expect(preview.sum == GitLineTotals(added: 4, removed: 2))
        #expect(preview.forecast == .clean)
        let commands = await runner.commands()
        #expect(commands.contains(["merge-tree", "--write-tree", "-z", "--name-only", "--no-messages", "refs/heads/main", "refs/heads/feat"]))
        #expect(commands.contains { $0.first == "diff" && $0.contains("refs/heads/main...refs/heads/feat") })
    }

    @Test("a saída 1 traz os arquivos em conflito")
    func conflicts() async throws {
        let (git, _) = git(tree: CommandResult(exitCode: 1, stdout: "0a1b\u{0}A b.swift\u{0}B.swift\u{0}", stderr: ""))
        #expect(try await git.mergePreview(source: "feat", into: "main", at: "/r").forecast == .conflicts(["A b.swift", "B.swift"]))
    }

    @Test("outra saída deixa a prévia sem resposta, sem falhar")
    func unknown() async throws {
        let (git, _) = git(tree: ScriptedGitRunner.fail(129))
        #expect(try await git.mergePreview(source: "feat", into: "main", at: "/r").forecast == .unknown)
    }

    @Test("os commits à frente saem de uma consulta só")
    func ahead() async throws {
        let runner = ScriptedGitRunner([(["for-each-ref"], ScriptedGitRunner.ok("refs/heads/feat/x\u{0}3 1\nrefs/heads/main\u{0}0 0\n"))])
        #expect(try await LocalGit(runner: runner).commitsAhead(of: "main", at: "/r") == ["feat/x": 3, "main": 0])
        #expect(await runner.commands().count == 1)
    }

    @Test("o merge sempre cria commit, com o nome curto da branch na mensagem")
    func mergeCommit() async throws {
        let runner = ScriptedGitRunner([(["merge"], ScriptedGitRunner.ok(""))])
        try await LocalGit(runner: runner).updateReference(.mergeCommit(GitReference(name: "feat", kind: .branch)), at: "/r")
        #expect(await runner.commands() == [["merge", "--no-ff", "-m", "Merge branch 'feat'", "--", "refs/heads/feat"]])
    }
}
