import Testing
import Domain

@Suite struct AgentIconTests {
    @Test func mapsNewAgentsToTheirMarks() {
        #expect(ModelProviderIcon.asset(for: ConnectorID("antigravity")) == "AntigravityMark")
        #expect(ModelProviderIcon.asset(for: ConnectorID("opencode")) == "OpenCodeMark")
    }
}
