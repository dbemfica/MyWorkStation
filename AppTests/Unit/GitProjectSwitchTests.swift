import Testing
import Foundation
import Adapters

@MainActor
@Suite("Git: troca de projeto")
struct GitProjectSwitchTests {
    private struct FakeRunner: CommandRunning {
        func run(_ executable: String, _ arguments: [String], workingDirectory: String?,
                 timeout: Double) async throws -> CommandResult {
            if arguments.contains("rev-parse") { return CommandResult(exitCode: 0, stdout: "\(workingDirectory ?? "")\n", stderr: "") }
            if arguments.contains("status") { return CommandResult(exitCode: 0, stdout: "# branch.head main\0", stderr: "") }
            return CommandResult(exitCode: 0, stdout: "", stderr: "")
        }
    }

    @Test("escolher um projeto aponta o Git para a pasta dele e atualiza o status")
    func selectingProjectSwitchesFolder() async {
        let git = GitController(git: LocalGit(runner: FakeRunner()))
        await git.setWorkspace("/tmp/mws-a")
        #expect(git.repository == "/tmp/mws-a")
        await git.selectProject("/tmp/mws-b")
        #expect(git.repository == "/tmp/mws-b")
        #expect(git.statuses["/tmp/mws-b"] != nil)
        #expect(git.projectDirectory == "/tmp/mws-b")
    }
}
