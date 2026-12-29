import Foundation
import Synchronization
import Testing
import Domain
import TestSupport
@testable import Application

/// O agente também edita arquivos pelo terminal. Cada comando que muda algo ganha a lista de arquivos no próprio trecho da conversa.
@MainActor
@Suite("Arquivos alterados por comandos")
struct CommandFileChangesTests {
    /// Pasta sintética: `write` muda um arquivo, e a comparação devolve o que mudou desde o ponto pedido.
    private final class Folder: WorkspaceCheckpointPort, Sendable {
        struct State {
            var log: [String] = []
            var steps: [String] = []
            var isOpen = true
            var fails = false
            var finals = 0
        }
        let state = Mutex(State())
        var steps: [String] { state.withLock { $0.steps } }
        func write(_ path: String) { state.withLock { $0.log.append(path) } }
        func hold() { state.withLock { $0.isOpen = false } }
        func release() { state.withLock { $0.isOpen = true } }

        func checkpoint(at directory: String, ref: String) async throws -> String? {
            state.withLock { s in
                if ref.hasSuffix("-depois") { s.finals += 1 }
                return "\(s.log.count)"
            }
        }
        func changes(since commit: String, at directory: String, ref: String) async throws -> WorkspaceStep? {
            // A foto é tirada no começo; `hold` segura só a resposta.
            let step = try state.withLock { s in
                s.steps.append(commit)
                if s.fails { throw NormalizedError(code: "git", message: "falhou") }
                let paths = Set(s.log[(Int(commit) ?? 0)...]).sorted()
                return WorkspaceStep(commit: "\(s.log.count)", root: "/repo",
                                     patch: paths.map { "diff --git a/\($0) b/\($0)\n@@ -1 +1 @@\n-a\n+b\n" }.joined())
            }
            while !state.withLock({ $0.isOpen }) { try? await Task.sleep(for: .milliseconds(2)) }
            return step
        }
        func diff(from: String, to: String?, at directory: String) async throws -> String { "" }
        func uncommittedDiff(at directory: String) async throws -> String { "" }
        func restore(_ commit: String, at directory: String, backupRef: String) async throws {}
    }

    private let runtime = FakeAgentRuntime(providerID: ConnectorID("codex"))
    private let folder = Folder()
    private let run = RunID("r1")

    private func start() async -> (SessionsController, SessionID) {
        let runtime = runtime
        let c = SessionsController(runtimeResolver: { $0 == runtime.providerID ? runtime : nil })
        c.catalog = [ModelDescriptor(id: "m", providerID: runtime.providerID, displayName: "M", vendor: "T", efforts: [], defaultEffort: nil,
                                     speeds: [], isDefault: true)]
        c.checkpointPort = folder
        c.observe(runtime)
        let id = c.createSession(project: "Portal", workingDirectory: "/repo")
        c.updateDraft(id, "troque o horário")
        #expect(c.send(id))
        await runtime.waitForRequests(1)
        runtime.emit(.accepted(runID: run, providerSessionRef: "ref"))
        return (c, id)
    }

    private func until(_ condition: () -> Bool) async {
        for _ in 0..<1000 where !condition() { try? await Task.sleep(for: .milliseconds(2)) }
        #expect(condition())
    }

    private func begin(_ id: String, _ kind: ActivityItem.Kind = .command, input: String? = nil) {
        runtime.emit(.activityStarted(ActivityItem(id: id, kind: kind, title: id, input: input)))
    }
    private func end(_ id: String, _ state: ActivityItem.State = .completed) {
        runtime.emit(.activityCompleted(ActivityUpdate(id: id, state: state)))
    }
    private func finish(_ c: SessionsController, _ id: SessionID) async {
        runtime.emit(.completed)
        await c.waitUntilIdle(id)
    }
    private func changes(_ c: SessionsController, _ id: SessionID) -> [ActivityItem] {
        c.session(id)?.activities.filter { $0.id.hasPrefix("arquivos-") } ?? []
    }
    private func paths(_ item: ActivityItem?) -> [String] { PatchFile.split(item?.output ?? "").map(\.path) }

    @Test("cada trecho mostra só o que mudou nele, ainda durante o turno")
    func eachSegmentHasItsOwnFiles() async throws {
        let (c, id) = await start()
        begin("c1")
        await until { c.session(id)?.activities.count == 1 }
        folder.write("a.cs")
        end("c1")
        await until { changes(c, id).count == 1 }
        #expect(c.isRunning(id))
        runtime.emit(.messageCompleted("Troquei. Agora os testes."))
        begin("c2")
        await until { c.session(id)?.activities.count == 3 }
        folder.write("b.cs"); folder.write("c.cs")
        end("c2")
        await until { changes(c, id).count == 2 }
        await finish(c, id)

        let session = try #require(c.session(id))
        #expect(changes(c, id).map { paths($0) } == [["a.cs"], ["b.cs", "c.cs"]])
        #expect(changes(c, id).allSatisfy { $0.kind == .fileChange && $0.state == .completed && $0.runID == run })
        let turn = try #require(ConversationTurn.blocks(in: session, hideActivity: false)
            .compactMap { if case .turn(let turn) = $0 { turn } else { nil } }.first)
        #expect(turn.segments.map { $0.activities.map(\.id) } == [["c1", "arquivos-c1"], ["c2", "arquivos-c2"]])
        #expect(folder.steps == ["0", "1"])
    }

    @Test("comando que falhou também pode ter alterado arquivos")
    func failedCommand() async {
        let (c, id) = await start()
        begin("c1")
        folder.write("a.cs")
        end("c1", .failed)
        await finish(c, id)
        #expect(changes(c, id).map { paths($0) } == [["a.cs"]])
    }

    @Test("comando só de leitura não cria grupo, e outra ferramenta nem consulta o Git")
    func readOnly() async {
        let (c, id) = await start()
        begin("c1"); end("c1")
        begin("busca", .search); end("busca")
        await finish(c, id)
        #expect(changes(c, id).isEmpty)
        #expect(folder.steps.count == 1)
    }

    @Test("edição informada pelo agente não aparece de novo no comando seguinte")
    func nativeEditIsNotRepeated() async {
        let (c, id) = await start()
        begin("e1", .fileChange, input: "/repo/a.cs")
        folder.write("a.cs")
        end("e1")
        await until { folder.steps.count == 1 }
        begin("c1")
        await until { c.session(id)?.activities.count == 2 }
        folder.write("b.cs")
        end("c1")
        await finish(c, id)
        #expect(changes(c, id).map { paths($0) } == [["b.cs"]])
    }

    @Test("depois da edição informada, o comando que altera o mesmo arquivo ganha o grupo")
    func commandAfterASettledEdit() async {
        let (c, id) = await start()
        begin("e1", .fileChange, input: "/repo/a.cs")
        folder.write("a.cs")
        end("e1")
        await until { folder.steps.count == 1 }
        try? await Task.sleep(for: .milliseconds(30))
        begin("c1")
        await until { c.session(id)?.activities.count == 2 }
        folder.write("a.cs")
        end("c1")
        await finish(c, id)
        #expect(changes(c, id).map { paths($0) } == [["a.cs"]])
    }

    @Test("comando que começa durante a foto da edição não perde o que alterou")
    func commandStartedWhileTheEditSettles() async {
        let (c, id) = await start()
        folder.hold()
        begin("e1", .fileChange, input: "/repo/a.cs")
        folder.write("a.cs"); folder.write("b.cs") // `b.cs` é do comando, que começou no mesmo instante.
        end("e1")
        await until { folder.steps.count == 1 }
        begin("c1")
        await until { c.session(id)?.activities.count == 2 }
        end("c1")
        await until { c.session(id)?.activities.last?.state == .completed }
        folder.release()
        await finish(c, id)
        #expect(changes(c, id).map { paths($0) } == [["b.cs"]])
    }

    @Test("ação de subagente mantém o autor")
    func subagent() async {
        let (c, id) = await start()
        runtime.emit(.subagentEvent(subagentID: "s1", event: .activityStarted(ActivityItem(id: "c1", kind: .command, title: "c1"))))
        folder.write("a.cs")
        runtime.emit(.subagentEvent(subagentID: "s1", event: .activityCompleted(ActivityUpdate(id: "c1", state: .completed))))
        await finish(c, id)
        #expect(changes(c, id).map(\.subagentID) == ["s1"])
    }

    @Test("comandos que terminam durante uma comparação dividem a seguinte")
    func burstSharesOneComparison() async {
        let (c, id) = await start()
        folder.hold()
        begin("c0"); end("c0")
        await until { folder.steps.count == 1 }
        for n in 1...5 {
            begin("c\(n)")
            folder.write("\(n).cs")
            end("c\(n)")
        }
        await until { c.session(id)?.activities.last { $0.id == "c5" }?.state == .completed }
        folder.release()
        await finish(c, id)
        #expect(folder.steps.count == 2)
        #expect(changes(c, id).map(\.id) == ["arquivos-c5"])
        #expect(paths(changes(c, id).first).count == 5)
    }

    @Test("resultado que chega depois de texto novo e do fim do turno fica no trecho do comando", arguments: [AgentEvent.completed, .cancelled])
    func lateResult(ending: AgentEvent) async throws {
        let (c, id) = await start()
        folder.hold()
        begin("c1")
        folder.write("a.cs")
        end("c1")
        await until { folder.steps.count == 1 }
        runtime.emit(.messageCompleted("Pronto."))
        runtime.emit(ending)
        await until { c.session(id)?.activeRunID == nil }
        // O ponto final espera a comparação.
        #expect(folder.state.withLock { $0.finals } == 0)
        folder.release()
        await c.waitUntilIdle(id)
        #expect(folder.state.withLock { $0.finals } == 1)
        let session = try #require(c.session(id))
        #expect(changes(c, id).map(\.afterMessageID) == [session.messages[0].id])
    }

    @Test("falha do Git e conversa excluída não deixam rastro")
    func failureAndDeletion() async {
        let (c, id) = await start()
        folder.state.withLock { $0.fails = true }
        begin("c1"); folder.write("a.cs"); end("c1")
        await until { folder.steps.count == 1 }
        folder.state.withLock { $0.fails = false }
        begin("c2"); end("c2")
        await until { changes(c, id).count == 1 }
        #expect(changes(c, id).map(\.id) == ["arquivos-c2"])
        folder.hold()
        begin("c3"); folder.write("b.cs"); end("c3")
        await until { folder.steps.count == 3 }
        c.deleteSession(id)
        folder.release()
        runtime.emit(.completed)
        try? await Task.sleep(for: .milliseconds(30))
        #expect(c.session(id) == nil)
    }

    @Test("turno iniciado pelo agente parte do fim do turno anterior")
    func agentStartedTurn() async {
        let (c, id) = await start()
        folder.write("a.cs")
        await finish(c, id)
        runtime.startOwnTurn(id, runID: RunID("r2"))
        begin("c1")
        await until { c.session(id)?.activities.count == 1 }
        folder.write("b.cs")
        end("c1")
        runtime.emit(.completed)
        await until { !c.isRunning(id) }
        #expect(changes(c, id).map { paths($0) } == [["b.cs"]])
        #expect(changes(c, id).first?.runID == RunID("r2"))
    }
}
