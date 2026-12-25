import Testing
import Domain
import TestSupport
@testable import Application

@MainActor
@Suite("Pastas usadas por sessões")
struct SessionFolderUseTests {
    @Test("sessão parada conta, na pasta ou dentro dela; pasta de nome parecido não")
    func idleSessionsCount() {
        let sessions = SessionsController(runtimeResolver: { _ in nil })
        let workspace = SessionWorkspaceController(sessions: sessions, git: FakeSessionGit(), checkpoints: FakeCheckpointPort(),
                                                   operations: OperationsController(), worktreeFolder: "/app", pullRequests: { _ in nil })
        _ = sessions.createSession(project: "P", workingDirectory: "/w/feat/Packages")
        #expect(workspace.isUsedBySession("/w/feat"))
        #expect(!workspace.isUsedBySession("/w/fe"))
        #expect(!workspace.isUsedBySession("/w/feat-2"))
    }
}
