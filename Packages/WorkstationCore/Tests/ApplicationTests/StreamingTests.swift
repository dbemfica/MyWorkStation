import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

/// O texto do agente chega em dezenas de trechos por segundo. A sessão publica no máximo uma mudança
/// por intervalo para a tela não refazer tudo a cada trecho, sem perder texto nem trocar a ordem.
@MainActor
@Suite("Texto do agente em andamento")
struct StreamingTests {
    let codex = ConnectorID("codex")

    /// Sessão com o turno aceito. Com `interval` longo, só o que força a publicação a faz acontecer.
    private func startedTurn(interval: Duration, steer: Bool = false) async -> (SessionsController, FakeAgentRuntime, SessionID) {
        let runtime = FakeAgentRuntime(providerID: codex)
        if steer { runtime.capabilities = AgentRuntimeCapabilities(steer: true) }
        let controller = SessionsController(runtimeResolver: { $0 == runtime.providerID ? runtime : nil })
        controller.catalog = [ModelDescriptor(id: "m", providerID: codex, displayName: "M", vendor: "V", efforts: [], defaultEffort: nil, speeds: [])]
        controller.streamInterval = interval
        let id = controller.createSession(project: "Portal")
        controller.setSelection(id, AgentSelection(providerID: codex, modelID: "m"))
        controller.updateDraft(id, "Oi")
        controller.send(id)
        await runtime.waitForRequests(1)
        runtime.emit(.accepted(runID: RunID("r1"), providerSessionRef: "t1"))
        return (controller, runtime, id)
    }

    private func wait(_ condition: () -> Bool) async {
        for _ in 0..<400 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
    }

    private func answer(_ controller: SessionsController, _ id: SessionID) -> String {
        controller.session(id)?.messages.filter { $0.role == .agent }.map(\.text).joined(separator: "|") ?? ""
    }

    @Test func manyChunksPublishFewChangesAndKeepTheWholeText() async {
        let (controller, runtime, id) = await startedTurn(interval: .seconds(60))
        await wait { controller.session(id)?.activeRunID != nil }
        var changes = 0
        controller.onChange = { changes += 1 }
        let chunks = (0..<200).map { "trecho \($0) " }
        for chunk in chunks { runtime.emit(.textDelta(chunk)) }
        runtime.emit(.completed)
        await controller.waitUntilIdle(id)
        #expect(answer(controller, id) == chunks.joined())
        #expect(changes < 10, "200 trechos publicaram \(changes) mudanças")
    }

    @Test func firstChunkAppearsAtOnceAndTheRestAfterTheInterval() async {
        let (controller, runtime, id) = await startedTurn(interval: .milliseconds(200))
        runtime.emit(.textDelta("Primeiro"))
        runtime.emit(.textDelta(" e resto"))
        await wait { !answer(controller, id).isEmpty }
        #expect(answer(controller, id) == "Primeiro")
        await wait { answer(controller, id) != "Primeiro" }
        #expect(answer(controller, id) == "Primeiro e resto")
        #expect(controller.session(id)?.status == .running)
    }

    @Test func textBeforeAnActionStaysAboveIt() async {
        let (controller, runtime, id) = await startedTurn(interval: .seconds(60))
        runtime.emit(.textDelta("Vou "))
        runtime.emit(.textDelta("listar."))
        runtime.emit(.activityStarted(ActivityItem(id: "a", kind: .command, title: "ls")))
        runtime.emit(.textDelta("Pronto"))
        runtime.emit(.textDelta("!"))
        runtime.emit(.completed)
        await controller.waitUntilIdle(id)
        #expect(answer(controller, id) == "Vou listar.|Pronto!")
        let first = controller.session(id)?.messages.first { $0.text == "Vou listar." }
        #expect(controller.session(id)?.activities.first?.afterMessageID == first?.id)
    }

    @Test func pendingTextGoesAboveASteeringMessage() async {
        let (controller, runtime, id) = await startedTurn(interval: .seconds(60), steer: true)
        runtime.emit(.textDelta("Um"))
        runtime.emit(.textDelta(" dois"))
        await wait { controller.hasPendingStream(id) }
        controller.updateDraft(id, "Mude o rumo")
        controller.submit(id, alternate: true)
        runtime.emit(.textDelta("Três"))
        runtime.emit(.completed)
        await controller.waitUntilIdle(id)
        let texts = controller.session(id)?.messages.map(\.text) ?? []
        #expect(texts == ["Oi", "Um dois", "Mude o rumo", "Três"])
    }

    @Test func commandOutputIsGroupedTooAndKeepsItsOrder() async {
        let (controller, runtime, id) = await startedTurn(interval: .seconds(60))
        runtime.emit(.activityStarted(ActivityItem(id: "a", kind: .command, title: "ls")))
        await wait { controller.session(id)?.activities.isEmpty == false }
        var changes = 0
        controller.onChange = { changes += 1 }
        for n in 0..<100 { runtime.emit(.activityUpdated(ActivityUpdate(id: "a", outputDelta: "\(n)\n"))) }
        runtime.emit(.activityCompleted(ActivityUpdate(id: "a", exitCode: 0)))
        runtime.emit(.completed)
        await controller.waitUntilIdle(id)
        #expect(controller.session(id)?.activities.first?.output == (0..<100).map { "\($0)\n" }.joined())
        #expect(changes < 10, "100 trechos de saída publicaram \(changes) mudanças")
    }

    /// Fechar o app ou salvar no meio do turno grava também o que ainda não foi publicado.
    @Test func flushingPublishesPendingText() async {
        let (controller, runtime, id) = await startedTurn(interval: .seconds(60))
        runtime.emit(.textDelta("Um"))
        runtime.emit(.textDelta(" dois"))
        await wait { controller.hasPendingStream(id) }
        #expect(answer(controller, id) == "Um")
        controller.flushStreams()
        #expect(answer(controller, id) == "Um dois")
        #expect(!controller.hasPendingStream(id))
    }

    @Test func deletingTheSessionDropsPendingText() async {
        let (controller, runtime, id) = await startedTurn(interval: .seconds(60))
        runtime.emit(.textDelta("Um"))
        runtime.emit(.textDelta(" dois"))
        await wait { controller.hasPendingStream(id) }
        controller.deleteSession(id)
        #expect(!controller.hasPendingStream(id))
        controller.flushStreams()
        #expect(controller.session(id) == nil)
    }
}
