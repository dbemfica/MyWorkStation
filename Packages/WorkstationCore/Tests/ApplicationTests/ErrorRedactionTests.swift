import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

/// Erro do sistema com uma credencial fictícia no texto.
private struct LeakyError: LocalizedError, CustomStringConvertible {
    static let secret = "ghp_" + String(repeating: "a1", count: 12)
    var description: String { "falhou com token=\(Self.secret)" }
    var errorDescription: String? { description }
}

private struct LeakyPorts: TerminalPort, ShellCommandPort, WindowCapturePort, LocalToolsPort {
    func start(directory: String, shell: String, columns: Int, rows: Int) async throws -> any TerminalProcess { throw LeakyError() }
    func start(_ command: String, directory: String, shell: String) async throws -> any ShellExecution { throw LeakyError() }
    func windows() async throws -> [CapturableWindow] { [] }
    func capture(_ window: CapturableWindow) async throws -> WindowCapture { throw LeakyError() }
    func skills(provider: ConnectorID, workingDirectory: String?) async -> [SkillInfo] { [] }
    func content(of skill: SkillInfo) async -> String? { nil }
    func install(provider: ConnectorID, name: String, description: String, body: String) async throws -> SkillInfo { throw LeakyError() }
    func remove(_ skill: SkillInfo) async throws { throw LeakyError() }
    func mcpServers(provider: ConnectorID, workingDirectory: String?) async -> [MCPServerInfo] { [] }
}

private struct LeakyRuntime: AgentRuntimePort {
    let providerID = ConnectorID("codex")
    let runtimeCapabilities = AgentRuntimeCapabilities.none
    func availableModels() async throws -> [ModelDescriptor] { [] }
    func startTurn(_ request: AgentTurnRequest) -> AsyncThrowingStream<AgentEvent, Error> {
        AsyncThrowingStream { $0.finish(throwing: LeakyError()) }
    }
    func cancelTurn(runID: RunID) async {}
    func respond(to approval: ApprovalRequest, decision: ApprovalDecision) async {}
}

private struct LeakyGit: SessionGitPort {
    func root(at directory: String) async throws -> String { directory }
    func currentBranch(at directory: String) async throws -> String? { "sessao/a" }
    func defaultBranch(at directory: String) async throws -> String? { "main" }
    func remoteURL(_ name: String, at directory: String) async throws -> String? { "git@github.com:acme/api.git" }
    func addWorktree(_ path: String, branch: String, at directory: String) async throws {}
    func removeWorktree(_ path: String, at directory: String) async throws {}
    func worktrees(at directory: String) async throws -> [GitWorktree] { [] }
    func commitAll(_ message: String, at directory: String) async throws {}
    func publish(remote: String, branch: String, at directory: String) async throws { throw LeakyError() }
}

private struct LeakyPullRequests: PullRequestsPort {
    func listPullRequests(repository: String?) async throws -> [PullRequest] { [] }
    func createPullRequest(_ draft: PullRequestDraft) async throws -> PullRequest { throw LeakyError() }
    func review(_ pr: PullRequest, action: ReviewAction, body: String) async throws {}
    func merge(_ pr: PullRequest, method: MergeMethod) async throws {}
    func pullRequest(repository: String, number: Int) async throws -> PullRequest? { nil }
}

@MainActor
@Suite("Erros de sistema não mostram credenciais")
struct ErrorRedactionTests {
    private let codex = ConnectorID("codex")

    /// Só booleanos no `#expect`: a falha não revela o valor.
    private func check(_ text: String?, _ location: SourceLocation = #_sourceLocation) {
        let hidden = text?.contains("[oculto]") == true
        let leaks = text?.contains(LeakyError.secret) == true
        #expect(hidden, sourceLocation: location)
        #expect(!leaks, sourceLocation: location)
    }

    @Test func terminal() async {
        let terminals = TerminalsController(port: LeakyPorts(), shell: "/bin/sh")
        let id = SessionID()
        await terminals.start(id, directory: "/repo")
        check(terminals.error(id)?.source)
    }

    @Test func windowCapture() async {
        let sessions = SessionsController(runtimeResolver: { _ in nil })
        let capture = CaptureController(sessions: sessions, windows: LeakyPorts(), devices: FakeDevices(), importImage: { _, _ in throw LeakyError() })
        let id = sessions.createSession(project: "P")
        check(await capture.attachWindow(CapturableWindow(id: 1, appName: "Notas", title: "Lista"), to: id)?.source)
    }

    @Test func shellCommand() async {
        let sessions = SessionsController(runtimeResolver: { _ in nil })
        let id = sessions.createSession(project: "P", workingDirectory: "/repo")
        sessions.updateDraft(id, "!ls")
        let shell = ShellCommandsController(sessions: sessions, port: LeakyPorts(), shell: "/bin/sh", home: "/casa")
        #expect(shell.runDraft(id))
        for _ in 0..<500 where sessions.session(id)?.activities.last?.state != .failed { try? await Task.sleep(for: .milliseconds(3)) }
        check(sessions.session(id)?.activities.last?.output)
    }

    @Test func skills() async {
        let tools = ToolsController(tools: LeakyPorts())
        await tools.install(provider: codex, name: "revisar", description: "", body: "")
        check(tools.lastError?.message)
        await tools.remove(SkillInfo(name: "revisar", description: "", path: "/x", source: ""), provider: codex)
        check(tools.lastError?.message)
        #expect(tools.lastError?.code == "skill-remove")
    }

    @Test func pushAndPullRequest() async throws {
        let sessions = SessionsController(runtimeResolver: { _ in nil })
        let operations = OperationsController()
        let workspace = SessionWorkspaceController(sessions: sessions, git: LeakyGit(), checkpoints: FakeCheckpointPort(), operations: operations,
                                                   worktreeFolder: "/app/worktrees",
                                                   pullRequests: { _ in (ConnectorID("github"), LeakyPullRequests()) })
        let id = sessions.createSession(project: "P", workingDirectory: "/repo")
        #expect(await workspace.requestPush(id))
        await operations.confirm()
        check("\(operations.state(for: "session-push", target: "origin · sessao/a"))")
        let target = try await workspace.pullRequestTarget(id)
        #expect(workspace.requestPullRequest(id, target: target, title: "Tela", body: "", isDraft: false))
        await operations.confirm()
        check("\(operations.state(for: "session-pr", target: "acme/api · sessao/a → main"))")
    }

    @Test func agentTurn() async {
        let sessions = SessionsController(runtimeResolver: { _ in LeakyRuntime() })
        let id = sessions.createSession(project: "P", workingDirectory: "/repo")
        sessions.setSelection(id, AgentSelection(providerID: codex, modelID: "m"))
        sessions.updateDraft(id, "oi")
        #expect(sessions.submit(id))
        await sessions.waitUntilIdle(id)
        check(sessions.session(id).map { "\($0)" })
    }
}
