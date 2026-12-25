import Testing
import Domain
import Application
@testable import Adapters

@Suite("Descritores oficiais")
struct OfficialDescriptorsTests {
    @Test func officialAndSimulatedConnectorsFormAValidRegistry() throws {
        let all: [any WorkstationConnector] = [
            PlannedConnector(descriptor: ConnectorDescriptors.codex, reason: "x"),
            PlannedConnector(descriptor: ConnectorDescriptors.claudeCode, reason: "x"),
            PlannedConnector(descriptor: ConnectorDescriptors.azureDevOps, reason: "x"),
            PlannedConnector(descriptor: ConnectorDescriptors.gitHub, reason: "x"),
            PlannedConnector(descriptor: ConnectorDescriptors.teams, reason: "x"),
            SimulatedAgentConnector(), SimulatedServiceConnector(),
        ]
        let registry = try ConnectorRegistry(all)
        #expect(registry.descriptors.map(\.displayName).prefix(5) ==
                ["Codex (OpenAI)", "Claude Code (Anthropic)", "Azure DevOps", "GitHub", "Microsoft Teams"])
    }

    @Test func agentsDeclareZeroEntriesAndAzureContributesOneArea() {
        #expect(ConnectorDescriptors.codex.navigation == .none)
        #expect(ConnectorDescriptors.claudeCode.navigation == .none)
        #expect(ConnectorDescriptors.azureDevOps.navigation.contributions.map(\.title) == ["Azure DevOps"])
        #expect(ConnectorDescriptors.gitHub.navigation.contributions.map(\.title) == ["GitHub"])
        #expect(ConnectorDescriptors.teams.navigation.contributions.map(\.title) == ["Teams"])
    }

    @Test func simulatedConnectorsAreIdentified() {
        #expect(SimulatedAgentConnector().descriptor.isSimulated)
        #expect(SimulatedServiceConnector().descriptor.isSimulated)
        #expect(!ConnectorDescriptors.codex.isSimulated)
    }

    @Test func simulatedAgentStreamsAndCompletes() async throws {
        let agent = SimulatedAgentConnector()
        _ = await agent.connect()
        let request = AgentTurnRequest(sessionID: SessionID(), providerSessionRef: nil, text: "Oi",
                                       selection: AgentSelection(providerID: agent.providerID, modelID: "sim-rapido"),
                                       context: [], workingDirectory: nil)
        var events: [AgentEvent] = []
        for try await e in agent.startTurn(request) { events.append(e) }
        guard case .accepted = events.first else { Issue.record("sem aceite"); return }
        #expect(events.last == .completed)
    }
}
