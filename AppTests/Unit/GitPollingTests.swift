import Adapters
import Foundation
import Observation
import os
import Testing

/// A consulta periódica do Git só trabalha com o app à vista e só avisa as telas quando algo mudou.
@MainActor
@Suite("Git: consulta periódica")
struct GitPollingTests {
    private final class Runner: CommandRunning, Sendable {
        let state = OSAllocatedUnfairLock(initialState: (commands: 0, file: "a.txt"))
        func run(_ executable: String, _ arguments: [String], workingDirectory: String?,
                 timeout: Double) async throws -> CommandResult {
            let file = state.withLock { $0.commands += 1; return $0.file }
            if arguments.contains("--verify") { return CommandResult(exitCode: 1, stdout: "", stderr: "") }
            if arguments.contains("rev-parse") { return CommandResult(exitCode: 0, stdout: "\(workingDirectory ?? "")\n", stderr: "") }
            if arguments.contains("status") {
                return CommandResult(exitCode: 0, stdout: "# branch.head main\u{0}1 .M N... 100644 100644 100644 aaaa aaaa \(file)\u{0}", stderr: "")
            }
            return CommandResult(exitCode: 0, stdout: "", stderr: "")
        }
    }

    private func opened() async -> (GitController, Runner) {
        let runner = Runner()
        let git = GitController(git: LocalGit(runner: runner))
        await git.setWorkspace("/sintetico")
        return (git, runner)
    }

    /// Diz se a mudança avisou quem lê o que o trilho e a tela de Git mostram.
    private func notifies(_ git: GitController, _ change: () async -> Void) async -> Bool {
        let notified = OSAllocatedUnfairLock(initialState: false)
        withObservationTracking { _ = (git.count, git.statuses, git.activeOperation) } onChange: { notified.withLock { $0 = true } }
        await change()
        return notified.withLock { $0 }
    }

    @Test("sem o app à vista, nenhum comando roda; ao voltar, a consulta continua")
    func hiddenAppRunsNothing() async throws {
        let (git, runner) = await opened()
        let before = runner.state.withLock { $0.commands }
        var visible = false
        var checks = 0
        let loop = Task { await git.refreshPeriodically(every: .milliseconds(1)) { checks += 1; return visible } }
        defer { loop.cancel() }
        for _ in 0..<1000 where checks < 5 { try await Task.sleep(for: .milliseconds(2)) }
        #expect(checks >= 5)
        #expect(runner.state.withLock { $0.commands } == before)
        visible = true
        for _ in 0..<1000 where runner.state.withLock({ $0.commands }) == before { try await Task.sleep(for: .milliseconds(2)) }
        #expect(runner.state.withLock { $0.commands } > before)
    }

    @Test("status igual não avisa as telas; status diferente avisa")
    func onlyChangesArePublished() async {
        let (git, runner) = await opened()
        #expect(git.count == 1)
        #expect(await notifies(git) { for _ in 0..<3 { await git.refresh(quietly: true) } } == false)
        runner.state.withLock { $0.file = "b.txt" }
        #expect(await notifies(git) { await git.refresh(quietly: true) })
    }
}
