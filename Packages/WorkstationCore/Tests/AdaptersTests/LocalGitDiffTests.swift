import Foundation
import Testing
import Domain
@testable import Adapters

/// Diff sem espaços, reversão de bloco, autoria e histórico do arquivo, com executor simulado.
@Suite("Git local: diff")
struct LocalGitDiffTests {
    private func git(_ rules: [([String], CommandResult)] = []) -> (LocalGit, ScriptedGitRunner) {
        let runner = ScriptedGitRunner(rules)
        return (LocalGit(runner: runner), runner)
    }

    private func ok(_ text: String) -> CommandResult { CommandResult(exitCode: 0, stdout: text, stderr: "") }
    private let change = GitChange(path: "a.txt", group: .pending, code: "M")
    private let patch = "--- a/a.txt\n+++ b/a.txt\n@@ -1 +1 @@\n-a\n+b\n"

    @Test("ignorar espaços usa a opção do Git, também para o índice")
    func whitespace() async throws {
        let (git, runner) = git()
        _ = try await git.diff(change, ignoringWhitespace: true, at: "/r")
        _ = try await git.diff(GitChange(path: "a.txt", group: .staged, code: "M"), ignoringWhitespace: true, at: "/r")
        let commands = await runner.commands()
        #expect(commands.allSatisfy { $0.contains("-w") && $0.suffix(2) == ["--", "a.txt"] })
        #expect(commands.last?.contains("--cached") == true)
    }

    @Test("reverter um bloco aplica o inverso no arquivo local, sem tocar no índice")
    func revert() async throws {
        let (git, runner) = git([(["diff"], ok(patch))])
        try await git.revertHunk(0, lines: [], from: patch, change: change, at: "/r")
        let command = try #require(await runner.commands().last)
        #expect(command.prefix(2) == ["apply", "--reverse"])
        #expect(!command.contains("--cached"))
        try await git.revertHunk(0, lines: [1], from: patch, change: change, at: "/r")
        #expect(await runner.commands().last?.contains("--recount") == true)
    }

    @Test("reverter é recusado quando o arquivo mudou ou a alteração está preparada")
    func revertRefusals() async throws {
        let (git, runner) = git([(["diff"], ok("outro"))])
        await #expect(throws: LocalGitError.self) { try await git.revertHunk(0, lines: [], from: patch, change: change, at: "/r") }
        await #expect(throws: LocalGitError.self) {
            try await git.revertHunk(0, lines: [], from: patch, change: GitChange(path: "a.txt", group: .staged, code: "M"), at: "/r")
        }
        #expect(await !runner.commands().contains { $0.first == "apply" })
    }

    private let porcelain = """
    c96313caf08719cfffc0e04020c1400b452bf414 2 1 1
    author Ana Lima
    author-mail <ana@example.com>
    author-time 100
    author-tz -0300
    summary três
    filename a.txt
    \tauthor-time 9
    0000000000000000000000000000000000000000 3 2 1
    author Not Committed Yet
    author-time 200
    summary Version of a.txt from a.txt
    filename a.txt
    \t

    """

    @Test("a autoria lê autor, data e commit; linha local fica sem commit")
    func blame() async throws {
        let (git, runner) = git([(["blame"], ok(porcelain))])
        let blame = try await git.blame(change, at: "/r")
        #expect(blame.side == .new)
        #expect(blame.lines == [
            GitBlameLine(number: 1, text: "author-time 9", commit: "c96313caf08719cfffc0e04020c1400b452bf414", author: "Ana Lima",
                         date: Date(timeIntervalSince1970: 100), summary: "três"),
            GitBlameLine(number: 2, text: "", commit: nil, author: "", date: Date(timeIntervalSince1970: 200), summary: ""),
        ])
        #expect(await runner.commands().last == ["blame", "--line-porcelain", "--", "a.txt"])
    }

    @Test("alteração preparada consulta o HEAD pelo nome antigo; arquivo novo não consulta nada")
    func blameSources() async throws {
        let (git, runner) = git()
        let staged = try await git.blame(GitChange(path: "b.txt", originalPath: "a.txt", group: .staged, code: "R"), at: "/r")
        #expect(staged.side == .old)
        #expect(await runner.commands().last == ["blame", "--line-porcelain", "HEAD", "--", "a.txt"])
        let count = await runner.commands().count
        let new = try await git.blame(GitChange(path: "c.txt", group: .pending, code: "?"), at: "/r")
        _ = try await git.blame(GitChange(path: "c.txt", group: .staged, code: "A"), at: "/r")
        #expect(new.lines.isEmpty)
        #expect(await runner.commands().count == count)
    }

    @Test("o histórico do arquivo segue o nome que ele tinha em cada commit")
    func revisions() async throws {
        let log = "\u{1}ccc\u{0}bbb\u{0}Ana\u{0}300\u{0}três\u{0}\nM\u{0}y z.txt\u{0}\u{1}bbb\u{0}aaa\u{0}Ana\u{0}200\u{0}dois\u{0}\nR100\u{0}x.txt\u{0}y z.txt\u{0}"
            + "\u{1}mmm\u{0}aaa ddd\u{0}Bia\u{0}150\u{0}merge\u{0}\u{1}aaa\u{0}\u{0}Bia\u{0}100\u{0}um\u{0}\nA\u{0}x.txt\u{0}"
        let (git, runner) = git([(["log", "--follow"], ok(log))])
        let revisions = try await git.revisions(of: "y z.txt", at: "/r")
        #expect(revisions.map(\.commit.id) == ["ccc", "bbb", "mmm", "aaa"])
        #expect(revisions.map(\.author) == ["Ana", "Ana", "Bia", "Bia"])
        #expect(revisions.map(\.file?.path) == ["y z.txt", "y z.txt", nil, "x.txt"])
        #expect(revisions[1].file?.previousPath == "x.txt")
        #expect(revisions[2].commit.parents == ["aaa", "ddd"])
        #expect(revisions[3].date == Date(timeIntervalSince1970: 100))
        #expect(await runner.commands().last?.suffix(2) == ["--", "y z.txt"])
    }
}
