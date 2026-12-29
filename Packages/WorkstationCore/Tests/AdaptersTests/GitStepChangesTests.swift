import Foundation
import Testing
import Application
@testable import Adapters

/// Comparação feita depois de cada comando do agente.
@Suite("Mudanças desde a última foto")
struct GitStepChangesTests {
    private func changes(_ responses: [(match: [String], result: CommandResult)]) async throws -> (step: WorkspaceStep?, runner: ScriptedGitRunner) {
        let runner = ScriptedGitRunner(responses)
        let git = GitCheckpoints(runner: runner, removeFile: { _ in }, copyFile: { _, _ in })
        return (try await git.changes(since: "antes", at: "/sintetico/repo/sub", ref: "refs/x"), runner)
    }

    @Test("guarda o ponto novo e devolve o diff, com o índice do usuário intocado")
    func returnsTheDiffAndTheNewPoint() async throws {
        let (step, runner) = try await changes([(["diff"], ScriptedGitRunner.ok("diff --git a/ação.txt b/ação.txt\n"))] + RuntimeWorkspaceTests.repo)
        #expect(step == WorkspaceStep(commit: "snapsha", root: "/sintetico/repo", patch: "diff --git a/ação.txt b/ação.txt\n"))
        let calls = await runner.calls, commands = await runner.commands()
        #expect(commands.last == ["update-ref", "refs/x", "snapsha"])
        let diff = try #require(calls.first { $0.arguments.contains("diff") })
        #expect(diff.arguments.contains("antes") && diff.arguments.contains("snapsha"))
        #expect(diff.environment["GIT_CONFIG_KEY_0"] == "core.quotePath")
        for name in ["read-tree", "add", "write-tree"] {
            let call = try #require(calls.first { $0.arguments.contains(name) })
            #expect(call.environment["GIT_INDEX_FILE"]?.hasPrefix("/sintetico/repo/.git/myworkstation-") == true)
        }
    }

    @Test("sem mudança, continua no ponto anterior e não grava referência")
    func nothingChanged() async throws {
        let (step, runner) = try await changes(RuntimeWorkspaceTests.repo)
        #expect(step == WorkspaceStep(commit: "antes", root: "/sintetico/repo", patch: ""))
        #expect(await !runner.commands().contains { $0.first == "update-ref" })
    }

    @Test("fora de um repositório não há o que comparar")
    func outsideARepository() async throws {
        let (step, _) = try await changes([(["rev-parse", "--show-toplevel"], ScriptedGitRunner.fail(128))])
        #expect(step == nil)
    }
}
