import Adapters
import Domain
import Foundation
import Observation
import os
import Testing
import TestSupport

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

    @Test("sem janela à vista, nenhum comando roda e nada acorda; ao voltar, a consulta vencida roda uma vez")
    func hiddenAppRunsNothing() async throws {
        let (git, runner) = await opened()
        let pace = VirtualPace()
        let round = git.makePolling(pace)
        @MainActor func commands() -> Int { runner.state.withLock { $0.commands } }
        /// Avança o relógio e diz quantas consultas terminaram.
        @MainActor func advance(_ time: Duration) async throws -> Bool {
            let before = commands()
            pace.advance(by: time)
            try await TestModel.waitUntil("a consulta termina") { !round.isRunning }
            return commands() > before
        }
        for (activity, interval) in [(WindowActivity.focused, 3), (.visible, 15)] {
            round.use(by: "janela", activity)
            _ = try await advance(.seconds(interval))
            #expect(try await advance(.seconds(interval) - .milliseconds(1)) == false)
            #expect(try await advance(.milliseconds(1)))
        }
        for activity in [WindowActivity.covered, .hidden] {
            round.use(by: "janela", activity)
            let wakeups = pace.wakeups
            #expect(try await advance(.seconds(600)) == false)
            #expect(pace.wakeups == wakeups && pace.pending == 0)
        }
        round.use(by: "janela", .visible)
        #expect(round.isRunning)
        #expect(try await advance(.zero))
        // Ida e volta rápida: ainda não venceu.
        round.use(by: "janela", .hidden)
        round.use(by: "janela", .focused)
        #expect(!round.isRunning && pace.pending == 1)
        round.release("janela")
        #expect(pace.pending == 0 && !round.isUsed)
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
