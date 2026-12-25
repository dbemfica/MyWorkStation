import Testing
import Domain
import Application
@testable import Adapters

@MainActor
@Suite("Conectores simulados após reabrir")
struct SimulatedRestoreTests {
    @Test func enabledSimulatedConnectorsRestoreAsReady() async throws {
        let agent = SimulatedAgentConnector()
        let service = SimulatedServiceConnector()
        let controller = ConnectorsController(registry: try ConnectorRegistry([agent, service]),
                                              enabled: [agent.descriptor.id, service.descriptor.id])
        await controller.refreshAll()
        #expect(controller.states[agent.descriptor.id]?.isEstablished == true)
        #expect(controller.railItems.count == 8)
    }

    @Test func notEnabledStaysDisconnected() async throws {
        let agent = SimulatedAgentConnector()
        let controller = ConnectorsController(registry: try ConnectorRegistry([agent]), enabled: [])
        await controller.refreshAll()
        #expect(controller.states[agent.descriptor.id] == .disconnected)
    }
}
