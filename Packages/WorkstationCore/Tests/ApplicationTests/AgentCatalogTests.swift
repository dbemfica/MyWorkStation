import Testing
import Domain
import TestSupport
@testable import Application

@MainActor
@Suite("Catálogo de modelos por conta")
struct AgentCatalogTests {
    @Test func catalogOnlyIncludesConnectedRuntimes() async {
        let codex = FakeAgentRuntime(providerID: ConnectorID("codex"))
        codex.models = [ModelDescriptor(id: "gpt-5.5", providerID: codex.providerID, displayName: "GPT-5.5", vendor: "OpenAI",
                                        efforts: [], defaultEffort: nil, speeds: [])]
        let catalog = AgentCatalog()
        let result = await catalog.load(runtimes: [codex], unavailable: [ConnectorID("claude-code"): "Indisponível"])
        #expect(result.models.map(\.id) == ["gpt-5.5"])
        #expect(result.notes[ConnectorID("claude-code")] == "Indisponível")
    }

    @Test func failingRuntimeIsReportedWithoutHidingOthers() async {
        let ok = FakeAgentRuntime(providerID: ConnectorID("a"))
        ok.models = [ModelDescriptor(id: "m", providerID: ok.providerID, displayName: "M", vendor: "V", efforts: [], defaultEffort: nil, speeds: [])]
        let failing = FailingRuntime(providerID: ConnectorID("b"))
        let result = await AgentCatalog().load(runtimes: [ok, failing], unavailable: [:])
        #expect(result.models.map(\.id) == ["m"])
        #expect(result.notes[ConnectorID("b")] != nil)
    }
}

final class FailingRuntime: AgentRuntimePort, @unchecked Sendable {
    let providerID: ConnectorID
    init(providerID: ConnectorID) { self.providerID = providerID }
    struct Boom: Error {}
    func availableModels() async throws -> [ModelDescriptor] { throw Boom() }
    func startTurn(_ request: AgentTurnRequest) -> AsyncThrowingStream<AgentEvent, Error> { AsyncThrowingStream { $0.finish() } }
    func cancelTurn(runID: RunID) async {}
    func respond(to approval: ApprovalRequest, decision: ApprovalDecision) async {}
}
