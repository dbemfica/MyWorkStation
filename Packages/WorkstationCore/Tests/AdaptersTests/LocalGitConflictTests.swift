import Foundation
import os
import Testing
import Domain
@testable import Adapters

/// Leitura e resolução de conflitos, com executor e arquivos simulados.
@Suite("Git local: conflitos")
struct LocalGitConflictTests {
    private static let merged = "<<<<<<< :2:a.txt\n1\n=======\n2\n>>>>>>> :3:a.txt\n"
    private static let working = "<<<<<<< HEAD\n1\n=======\n2\n>>>>>>> main\n"
    private static let status = ScriptedGitRunner.ok("u UU N... 1 1 1 1 a b c a.txt\0")
    private let change = GitChange(path: "a.txt", group: .conflict, code: "U")

    private final class Disk: Sendable {
        let text: OSAllocatedUnfairLock<String?>
        init(_ value: String?) { text = OSAllocatedUnfairLock(initialState: value) }
        var files: GitWorkingFiles {
            GitWorkingFiles(read: { [text] _ in text.withLock { $0.map { Data($0.utf8) } } },
                            write: { [text] data, _ in text.withLock { $0 = String(decoding: data, as: UTF8.self) } })
        }
    }

    private func git(_ disk: Disk, merged: CommandResult = CommandResult(exitCode: 1, stdout: merged, stderr: ""),
                     missing: String? = nil) -> (LocalGit, ScriptedGitRunner) {
        var rules: [([String], CommandResult)] = [(["status"], Self.status), (["merge-file"], merged)]
        if let missing { rules.append((["show", missing], ScriptedGitRunner.fail(128))) }
        rules += [(["show", ":1:a.txt"], ScriptedGitRunner.ok("0\n")), (["show", ":2:a.txt"], ScriptedGitRunner.ok("1\n")),
                  (["show", ":3:a.txt"], ScriptedGitRunner.ok("2\n"))]
        let runner = ScriptedGitRunner(rules)
        return (LocalGit(runner: runner, workingFiles: disk.files), runner)
    }

    @Test("o arquivo como o Git deixou não conta como editado, apesar dos nomes nos marcadores")
    func untouched() async throws {
        let conflict = try await git(Disk(Self.working)).0.conflict(change, at: "/r")
        #expect(conflict.base == "0\n" && conflict.current == "1\n" && conflict.incoming == "2\n")
        #expect(!conflict.isEditedOutside)
    }

    @Test("resolvido ou mexido fora do app é reconhecido", arguments: ["1\n", "<<<<<<< HEAD\n1\nx\n=======\n2\n>>>>>>> main\n"])
    func edited(text: String) async throws {
        #expect(try await git(Disk(text)).0.conflict(change, at: "/r").isEditedOutside)
    }

    @Test("sem a comparação do Git, só marcadores ausentes contam como edição")
    func fallback() async throws {
        let failed = ScriptedGitRunner.fail(255)
        #expect(try await !git(Disk(Self.working), merged: failed).0.conflict(change, at: "/r").isEditedOutside)
        #expect(try await git(Disk("1\n"), merged: failed).0.conflict(change, at: "/r").isEditedOutside)
    }

    @Test("excluído num dos lados vem sem aquela versão e sem comparar")
    func deletedSide() async throws {
        let (git, runner) = git(Disk("2\n"), missing: ":2:a.txt")
        let conflict = try await git.conflict(change, at: "/r")
        #expect(conflict.current == nil && conflict.incoming == "2\n")
        #expect(!conflict.isEditedOutside)
        #expect(await !runner.commands().contains { $0.first == "merge-file" })
    }

    @Test("resolver grava o texto e prepara o arquivo")
    func resolve() async throws {
        let disk = Disk(Self.working)
        let (git, runner) = git(disk)
        try await git.resolve(change, original: Self.working, with: "1\n2\n", at: "/r")
        #expect(disk.text.withLock { $0 } == "1\n2\n")
        #expect(await runner.commands().last?.first == "add")
    }

    @Test("resolver removendo usa o git rm, sem gravar")
    func remove() async throws {
        let disk = Disk("2\n")
        let (git, runner) = git(disk)
        try await git.resolve(change, original: "2\n", with: nil, at: "/r")
        #expect(await runner.commands().last == ["rm", "--quiet", "--", "a.txt"])
        #expect(disk.text.withLock { $0 } == "2\n")
    }

    @Test("arquivo que mudou depois da leitura não é gravado nem removido", arguments: ["x\n", nil])
    func stale(result: String?) async throws {
        let disk = Disk("mudou\n")
        let (git, runner) = git(disk)
        await #expect(throws: LocalGitError.self) { try await git.resolve(change, original: Self.working, with: result, at: "/r") }
        #expect(disk.text.withLock { $0 } == "mudou\n")
        #expect(await !runner.commands().contains { ["add", "rm"].contains($0.first) })
    }
}
