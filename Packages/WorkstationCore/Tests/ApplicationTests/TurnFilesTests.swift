import Foundation
import Synchronization
import Testing
import Domain
import TestSupport
@testable import Application

/// O diff entre dois pontos de um turno fechado não muda: o Git é consultado uma vez, mesmo sem arquivos alterados.
@MainActor
@Suite("Arquivos do turno")
struct TurnFilesTests {
    let agent = ConnectorID("fake")
    let patch = "diff --git a/a.txt b/a.txt\n--- a/a.txt\n+++ b/a.txt\n@@ -1 +1 @@\n-a\n+b\n"

    /// Pontos que só respondem quando o teste libera.
    private final class SlowCheckpoints: WorkspaceCheckpointPort, Sendable {
        let calls = Mutex<[String]>([])
        let open = Mutex(false)
        func release() { open.withLock { $0 = true } }
        func checkpoint(at directory: String, ref: String) async throws -> String? { nil }
        func diff(from: String, to: String?, at directory: String) async throws -> String {
            calls.withLock { $0.append(from) }
            while !open.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(2)) }
            return "diff --git a/\(from) b/\(from)\n@@ -1 +1 @@\n+x"
        }
        func uncommittedDiff(at directory: String) async throws -> String { "" }
        func restore(_ commit: String, at directory: String, backupRef: String) async throws {}
    }

    private func make(_ port: any WorkspaceCheckpointPort, after: String? = "depois") -> (SessionsController, SessionWorkspaceController, SessionID, UUID) {
        let sessions = SessionsController(runtimeResolver: { _ in nil })
        var session = AgentSession(title: "S", project: "P", selection: AgentSelection(providerID: agent, modelID: "m"))
        let message = Message(role: .user, text: "Oi")
        session.messages = [message]
        session.recordCheckpoint(FileCheckpoint(messageID: message.id, directory: "/sintetico", before: "antes"))
        if let after { session.completeCheckpoint(messageID: message.id, after: after) }
        sessions.restore(sessions: [session], selected: session.id, favorites: [])
        let workspace = SessionWorkspaceController(sessions: sessions, git: nil, checkpoints: port, operations: OperationsController(),
                                                   worktreeFolder: "/sintetico/worktrees", pullRequests: { _ in nil })
        return (sessions, workspace, session.id, message.id)
    }

    @Test("turno fechado consulta o Git uma vez, com ou sem arquivos", arguments: [true, false])
    func closedTurnIsAskedOnce(empty: Bool) async throws {
        let port = FakeCheckpointPort()
        port.patch = empty ? "" : patch
        let (_, workspace, id, message) = make(port)
        #expect(workspace.loadedTurnFiles(id, message) == nil)
        for _ in 0..<3 { #expect(try await workspace.changes(id, .turn(message)).count == (empty ? 0 : 1)) }
        #expect(workspace.loadedTurnFiles(id, message)?.count == (empty ? 0 : 1))
        #expect(port.diffs.count == 1)
    }

    @Test("turno aberto compara com a pasta atual e não é guardado")
    func openTurnIsAlwaysAsked() async throws {
        let port = FakeCheckpointPort()
        let (_, workspace, id, message) = make(port, after: nil)
        for _ in 0..<2 { _ = try await workspace.changes(id, .turn(message)) }
        #expect(port.diffs.count == 2)
        #expect(workspace.loadedTurnFiles(id, message) == nil)
    }

    @Test("pedidos simultâneos dividem a consulta, e cancelar um não derruba o outro")
    func simultaneousRequestsShareTheCall() async throws {
        let port = SlowCheckpoints()
        let (_, workspace, id, message) = make(port)
        let first = Task { try await workspace.changes(id, .turn(message)) }
        let second = Task { try await workspace.changes(id, .turn(message)) }
        for _ in 0..<200 where port.calls.withLock({ $0.isEmpty }) { try await Task.sleep(for: .milliseconds(2)) }
        first.cancel()
        port.release()
        #expect(try await second.value.map(\.path) == ["antes"])
        #expect(port.calls.withLock { $0.count } == 1)
    }

    @Test("novo ponto da mesma mensagem não recebe o resultado do anterior")
    func newCheckpointIsAskedAgain() async throws {
        let port = FakeCheckpointPort()
        let (sessions, workspace, id, message) = make(port)
        _ = try await workspace.changes(id, .turn(message))
        port.patch = patch
        sessions.mutate(id) {
            $0.recordCheckpoint(FileCheckpoint(messageID: message, directory: "/sintetico", before: "outro"))
            $0.completeCheckpoint(messageID: message, after: "fim")
        }
        #expect(workspace.loadedTurnFiles(id, message) == nil)
        #expect(try await workspace.changes(id, .turn(message)).count == 1)
        #expect(port.diffs.count == 2)
    }

    @Test("falha não é guardada")
    func failureIsRetried() async throws {
        let failing = FailingOnce()
        let (_, workspace, id, message) = make(failing)
        await #expect(throws: NormalizedError.self) { try await workspace.changes(id, .turn(message)) }
        #expect(try await workspace.changes(id, .turn(message)).isEmpty)
    }

    private final class FailingOnce: WorkspaceCheckpointPort, Sendable {
        let failed = Mutex(false)
        func checkpoint(at directory: String, ref: String) async throws -> String? { nil }
        func diff(from: String, to: String?, at directory: String) async throws -> String {
            let first = failed.withLock { let first = !$0; $0 = true; return first }
            if first { throw NormalizedError(code: "x", message: "falhou") }
            return ""
        }
        func uncommittedDiff(at directory: String) async throws -> String { "" }
        func restore(_ commit: String, at directory: String, backupRef: String) async throws {}
    }
}
