import Foundation
import Testing
@testable import Adapters

/// O ponto de restauração parte de uma cópia do índice do usuário só pelas datas já conhecidas dos arquivos:
/// sem elas, o Git relê o repositório inteiro a cada mensagem.
@Suite("Índice do ponto de restauração")
struct GitCheckpointIndexTests {
    final class Copies: @unchecked Sendable {
        private let lock = NSLock()
        private var _pairs: [[String]] = []
        var pairs: [[String]] { lock.withLock { _pairs } }
        func add(_ from: String, _ to: String) { lock.withLock { _pairs.append([from, to]) } }
    }

    private func checkpoint(_ extra: [(match: [String], result: CommandResult)] = [], copyFails: Bool = false)
        async throws -> (commands: [[String]], calls: [ScriptedGitRunner.Call], copies: [[String]], removed: [String]) {
        let runner = ScriptedGitRunner(extra + RuntimeWorkspaceTests.repo)
        let removed = RemovedFiles(), copies = Copies()
        let git = GitCheckpoints(runner: runner, removeFile: { removed.add($0) }, copyFile: { from, to in
            if copyFails { throw CocoaError(.fileReadNoSuchFile) }
            copies.add(from, to)
        })
        _ = try await git.checkpoint(at: "/sintetico/repo", ref: "refs/x")
        return (await runner.commands(), await runner.calls, copies.pairs, removed.paths)
    }

    @Test("a cópia do índice volta ao conteúdo do HEAD e mantém as datas conhecidas")
    func reusesTheKnownFileDates() async throws {
        let r = try await checkpoint([(["ls-files", "-v"], ScriptedGitRunner.ok("H a.txt\0H b.txt\0"))])
        let copy = try #require(r.copies.first)
        #expect(r.copies.count == 1)
        #expect(copy.first == "/sintetico/repo/.git/index")
        #expect(copy.last?.hasPrefix("/sintetico/repo/.git/myworkstation-") == true)
        // `--reset`: arquivo ignorado e adicionado à força não entra no ponto, senão restaurar o apagaria.
        let reset = try #require(r.commands.firstIndex(of: ["read-tree", "--reset", "HEAD"]))
        let add = try #require(r.commands.firstIndex(of: ["add", "-A", "--", "."]))
        #expect(reset < add)
        #expect(!r.commands.contains(["read-tree", "HEAD"]))
        // Todo comando que mexe em índice usa a cópia, nunca o do usuário.
        for name in ["ls-files", "read-tree", "add", "write-tree"] {
            let call = try #require(r.calls.first { $0.arguments.contains(name) })
            #expect(call.environment["GIT_INDEX_FILE"] == copy.last)
        }
        #expect(r.removed == [copy.last])
    }

    @Test("o diff traz nomes com acento como estão no disco")
    func diffKeepsAccentedNames() async throws {
        let runner = ScriptedGitRunner(RuntimeWorkspaceTests.repo)
        let git = GitCheckpoints(runner: runner, removeFile: { _ in })
        _ = try? await git.diff(from: "a1", to: "b2", at: "/sintetico/repo")
        let call = try #require(await runner.calls.last { $0.arguments.contains("diff") })
        #expect(call.environment["GIT_CONFIG_KEY_0"] == "core.quotePath")
        #expect(call.environment["GIT_CONFIG_VALUE_0"] == "false")
    }

    @Test("índice com arquivo que o Git não confere é lido do zero", arguments: ["h a.txt\0", "H a.txt\0S b.txt\0", "H a.txt\0s b.txt\0"])
    func hiddenChangesForceACleanIndex(listing: String) async throws {
        let r = try await checkpoint([(["ls-files", "-v"], ScriptedGitRunner.ok(listing))])
        #expect(r.commands.contains(["read-tree", "HEAD"]))
        #expect(!r.commands.contains(["read-tree", "--reset", "HEAD"]))
        // A cópia sai antes da leitura do zero, e o índice novo sai no fim.
        #expect(r.removed.count == 2)
    }

    @Test("sem índice para copiar, ou com a cópia recusada, o ponto ainda é criado", arguments: [true, false])
    func fallsBackToACleanIndex(copyFails: Bool) async throws {
        let r = try await checkpoint([(["read-tree", "--reset", "HEAD"], ScriptedGitRunner.fail(128))], copyFails: copyFails)
        #expect(r.commands.contains(["read-tree", "HEAD"]))
        #expect(r.commands.contains(["write-tree"]))
        #expect(r.commands.last == ["update-ref", "refs/x", "snapsha"])
    }
}
