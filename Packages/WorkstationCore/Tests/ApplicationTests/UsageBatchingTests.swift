import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

/// Uso e cota chegam no meio da resposta: entram no lote do texto, sem publicar a sessão a cada aviso.
@MainActor
@Suite("Uso e cota no lote da resposta")
struct UsageBatchingTests {
    let agent = ConnectorID("fake")

    private func started() async -> (SessionsController, FakeAgentRuntime, SessionID) {
        let runtime = FakeAgentRuntime(providerID: agent)
        let controller = SessionsController(runtimeResolver: { _ in runtime })
        controller.streamInterval = .seconds(60)
        let session = AgentSession(title: "S", project: "P", selection: AgentSelection(providerID: agent, modelID: "m"))
        controller.restore(sessions: [session], selected: session.id, favorites: [])
        let id = session.id
        controller.updateDraft(id, "Oi")
        controller.send(id)
        await runtime.waitForRequests(1)
        runtime.emit(.accepted(runID: RunID("r"), providerSessionRef: nil))
        await settle { controller.session(id)?.activeRunID != nil }
        return (controller, runtime, id)
    }

    private func settle(_ condition: () -> Bool) async {
        for _ in 0..<400 where !condition() { try? await Task.sleep(for: .milliseconds(3)) }
        #expect(condition())
    }

    @Test("20 avisos de uso entre 200 trechos não quebram o lote")
    func usageDoesNotSplitTheBatch() async throws {
        let (controller, runtime, id) = await started()
        var changes = 0
        controller.onChange = { changes += 1 }
        var expected = ""
        for i in 0..<200 {
            expected += "t\(i) "
            runtime.emit(.textDelta("t\(i) "))
            if i % 10 == 9 { runtime.emit(.usageUpdated(TokenUsage(inputTokens: i, outputTokens: 1))) }
        }
        runtime.emit(.usageUpdated(TokenUsage(contextTokens: 900)))
        runtime.emit(.usageUpdated(TokenUsage(inputTokens: 500, outputTokens: 7, contextWindow: 10_000)))
        runtime.emit(.usageLimitsUpdated([]))
        await settle { controller.usageLimits[agent] != nil }
        // Só o primeiro trecho saiu; o resto espera o intervalo.
        #expect(changes == 1)
        controller.flushStreams()
        #expect(changes == 2)
        let session = try #require(controller.session(id))
        #expect(session.messages.last?.text == expected)
        #expect(session.usageRecords.count == 1)
        #expect(session.usageRecords.first?.runID == RunID("r"))
        #expect(session.usageRecords.first?.usage.inputTokens == 500)
        // Avisos parciais se completam.
        #expect(session.contextUsage?.contextTokens == 900)
        #expect(session.contextUsage?.contextWindow == 10_000)
        #expect(controller.projection(id)?.contextUsage == session.contextUsage)
        runtime.emit(.completed)
        await controller.waitUntilIdle(id)
        #expect(controller.session(id)?.usageRecords.count == 1)
    }

    @Test("uso guarda o modelo de quando chegou e o fim do turno não o perde")
    func usageKeepsItsModelAndSurvivesTheEnd() async throws {
        let (controller, runtime, id) = await started()
        runtime.emit(.sessionInfo(RuntimeSessionInfo(model: "efetivo-1")))
        runtime.emit(.textDelta("a"))
        runtime.emit(.usageUpdated(TokenUsage(inputTokens: 3, outputTokens: 1)))
        runtime.emit(.completed)
        await controller.waitUntilIdle(id)
        let record = try #require(controller.session(id)?.usageRecords.first)
        #expect(record.modelID == "efetivo-1")
        #expect(record.usage.inputTokens == 3)
        #expect(controller.session(id)?.status == .completed)
    }

    @Test("cota não altera a sessão: a data e o salvamento ficam como estão")
    func quotaLeavesTheSessionAlone() async throws {
        let (controller, runtime, id) = await started()
        let before = controller.session(id)
        var changes = 0
        controller.onChange = { changes += 1 }
        runtime.emit(.usageLimitsUpdated([]))
        await settle { controller.usageLimits[agent] != nil }
        #expect(changes == 0)
        #expect(controller.session(id) == before)
        controller.deleteSession(id)
        #expect(controller.session(id) == nil)
    }
}
