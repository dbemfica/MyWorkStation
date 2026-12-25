import Testing
@testable import Domain

@Suite("Seleção de agente e modelo")
struct ModelSelectionTests {
    let codex = ConnectorID("codex")
    var gpt: ModelDescriptor {
        ModelDescriptor(id: "gpt-5.5", providerID: codex, displayName: "GPT-5.5", vendor: "OpenAI",
                        efforts: ["low", "medium", "high"], defaultEffort: "medium", speeds: ["standard", "fast"])
    }
    var mini: ModelDescriptor {
        ModelDescriptor(id: "gpt-mini", providerID: codex, displayName: "GPT Mini", vendor: "OpenAI",
                        efforts: [], defaultEffort: nil, speeds: [])
    }

    @Test func keepsCompatibleEffortAndSpeed() {
        let selection = AgentSelection(providerID: codex, modelID: "gpt-5.5", effort: "high", speed: "fast")
        let normalized = selection.normalized(for: gpt)
        #expect(normalized.selection.effort == "high")
        #expect(normalized.selection.speed == "fast")
        #expect(normalized.adjustments.isEmpty)
    }

    @Test func dropsUnsupportedOptionsAndReportsAdjustment() {
        let selection = AgentSelection(providerID: codex, modelID: "gpt-mini", effort: "high", speed: "fast")
        let normalized = selection.normalized(for: mini)
        #expect(normalized.selection.effort == nil)
        #expect(normalized.selection.speed == nil)
        #expect(normalized.adjustments == [.effortRemoved("high"), .speedRemoved("fast")])
    }

    @Test func unsupportedEffortFallsBackToDefault() {
        let selection = AgentSelection(providerID: codex, modelID: "gpt-5.5", effort: "max", speed: nil)
        let normalized = selection.normalized(for: gpt)
        #expect(normalized.selection.effort == "medium")
        #expect(normalized.adjustments == [.effortChanged(from: "max", to: "medium")])
    }

    @Test func searchIgnoresCaseAndDiacritics() {
        let models = [gpt, mini, ModelDescriptor(id: "sonnet", providerID: ConnectorID("claude-code"),
                                                 displayName: "Claude Sônnet", vendor: "Anthropic",
                                                 efforts: [], defaultEffort: nil, speeds: [])]
        #expect(ModelSearch.filter(models, query: "SONNET").map(\.id) == ["sonnet"])
        #expect(ModelSearch.filter(models, query: "openai mini").map(\.id) == ["gpt-mini"])
        #expect(ModelSearch.filter(models, query: "").count == 3)
        #expect(ModelSearch.filter(models, query: "inexistente").isEmpty)
    }
}
