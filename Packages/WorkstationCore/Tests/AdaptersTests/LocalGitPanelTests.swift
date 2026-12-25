import Foundation
import Testing
import Domain
@testable import Adapters

/// Consultas e ações da barra lateral do Git, com executor simulado.
@Suite("Git local: painel")
struct LocalGitPanelTests {
    private func git(_ rules: [([String], CommandResult)] = [], metadata: GitMetadataFiles = GitMetadataFiles()) -> (LocalGit, ScriptedGitRunner) {
        let runner = ScriptedGitRunner(rules)
        return (LocalGit(runner: runner, metadata: metadata), runner)
    }

    private func ok(_ text: String) -> CommandResult { CommandResult(exitCode: 0, stdout: text, stderr: "") }

    @Test("os totais separam índice e disco, seguem o novo nome e ignoram binários")
    func totals() async throws {
        let (git, runner) = git([
            (["--no-optional-locks", "diff", "--numstat", "-z", "--cached"], ok("8\t2\tA.swift\u{0}1\t1\t\u{0}old\nname\u{0}new name\u{0}")),
            (["--no-optional-locks", "diff", "--numstat", "-z"], ok("3\t0\tA.swift\u{0}-\t-\tlogo.png\u{0}")),
        ])
        let totals = try await git.lineTotals(at: "/r")
        #expect(totals[GitChange(path: "A.swift", group: .staged, code: "M").id] == GitLineTotals(added: 8, removed: 2))
        #expect(totals[GitChange(path: "new name", group: .staged, code: "R").id] == GitLineTotals(added: 1, removed: 1))
        #expect(totals[GitChange(path: "A.swift", group: .pending, code: "M").id] == GitLineTotals(added: 3, removed: 0))
        #expect(totals.count == 3)
        #expect(await runner.commands().allSatisfy { $0.first == "--no-optional-locks" })
    }

    @Test("branches, remotas e tags vêm com data; o atalho origin/HEAD fica de fora")
    func references() async throws {
        let (git, _) = git([(["for-each-ref"], ok("refs/heads/main\u{0}100\u{0}\nrefs/remotes/origin/HEAD\u{0}100\u{0}refs/remotes/origin/main\n" +
            "refs/remotes/origin/main\u{0}90\u{0}\nrefs/tags/v1\u{0}\u{0}\n"))])
        let refs = try await git.references(at: "/r")
        #expect(refs.map(\.id) == ["refs/heads/main", "refs/remotes/origin/main", "refs/tags/v1"])
        #expect(refs.map(\.date) == [Date(timeIntervalSince1970: 100), Date(timeIntervalSince1970: 90), nil])
    }

    @Test("as datas dos stashes são ligadas ao commit, não à posição")
    func stashDates() async throws {
        let (git, _) = git([(["stash", "list"], ok("aaa\u{0}100\u{0}bbb\u{0}50\u{0}"))])
        #expect(try await git.stashDates(at: "/r") == ["aaa": Date(timeIntervalSince1970: 100), "bbb": Date(timeIntervalSince1970: 50)])
    }

    @Test("o último commit traz hash e mensagem inteira; repositório sem commits não é erro")
    func head() async throws {
        let (git, _) = git([(["log", "-1"], ok("abcdef1234\u{0}título\n\ncorpo\n"))])
        #expect(try await git.head(at: "/r") == GitHead(id: "abcdef1234", message: "título\n\ncorpo"))
        let (empty, _) = self.git([(["log", "-1"], ScriptedGitRunner.fail(128))])
        #expect(try await empty.head(at: "/r") == nil)
    }

    @Test("o fim de linha sai do arquivo em disco", arguments: [
        ("i/lf    w/crlf  attr/                 \ta.txt\n", GitLineEnding.crlf),
        ("i/lf    w/lf    attr/text=auto        \ta.txt\n", .lf),
        ("i/lf    w/mixed attr/                 \ta.txt\n", .mixed),
    ])
    func lineEnding(output: String, expected: GitLineEnding) async throws {
        let (git, runner) = git([(["ls-files", "--eol"], ok(output))])
        #expect(try await git.lineEnding(of: "a.txt", at: "/r") == expected)
        #expect(await runner.commands().last?.suffix(2) == ["--", "a.txt"])
    }

    @Test("arquivo binário ou apagado não tem fim de linha")
    func noLineEnding() async throws {
        let (git, _) = git([(["ls-files", "--eol"], ok("i/-text w/-text attr/ \ta.png\n"))])
        #expect(try await git.lineEnding(of: "a.png", at: "/r") == nil)
    }

    @Test("a data do último fetch vem do arquivo do Git, sem processo")
    func lastFetch() async throws {
        let date = Date(timeIntervalSince1970: 100)
        let metadata = GitMetadataFiles(exists: { ["/r/.git", "/r/.git/HEAD", "/r/.git/FETCH_HEAD"].contains($0) }, read: { _ in nil },
                                        modified: { $0 == "/r/.git/FETCH_HEAD" ? date : nil })
        let (git, runner) = git(metadata: metadata)
        #expect(await git.lastFetch(at: "/r") == date)
        #expect(await runner.calls.isEmpty)
    }

    @Test("criar já trocando, acompanhar remota e fetch padrão usam os comandos do Git")
    func actions() async throws {
        let (git, runner) = git()
        try await git.updateReference(.createAndSwitch("nova"), at: "/r")
        try await git.updateReference(.track(GitReference(name: "origin/a", kind: .remote)), at: "/r")
        try await git.updateRemote(.fetchDefault, at: "/r")
        try await git.recover(.amendKeepingMessage, at: "/r")
        #expect(await runner.commands() == [
            ["switch", "-c", "nova"],
            ["switch", "--track", "refs/remotes/origin/a"],
            ["fetch"],
            ["commit", "--amend", "--no-edit"],
        ])
    }

    @Test("um nome de branch que começa com hífen não vira opção")
    func branchNameIsNotAnOption() async throws {
        let (git, runner) = git()
        await #expect(throws: LocalGitError.self) { try await git.updateReference(.createAndSwitch("--orphan"), at: "/r") }
        #expect(await runner.calls.isEmpty)
    }

    @Test("descartar vários restaura os rastreados e apaga os não rastreados")
    func discardMany() async throws {
        let (git, runner) = git()
        try await git.recover(.discardAll([GitChange(path: "a", group: .pending, code: "M"), GitChange(path: "n", group: .pending, code: "?"),
                                           GitChange(path: "b", group: .pending, code: "D")]), at: "/r")
        #expect(await runner.commands() == [["restore", "--worktree", "--", "a", "b"], ["clean", "-f", "--", "n"]])
    }

    @Test("descartar recusa a lista inteira se algum item não for alteração do disco")
    func discardRejectsStaged() async throws {
        let (git, runner) = git()
        await #expect(throws: LocalGitError.self) {
            try await git.recover(.discardAll([GitChange(path: "a", group: .pending, code: "M"), GitChange(path: "b", group: .staged, code: "M")]), at: "/r")
        }
        #expect(await runner.calls.isEmpty)
    }
}
