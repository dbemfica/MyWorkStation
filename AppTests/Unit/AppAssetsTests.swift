import AppKit
import Testing
import Domain
import Adapters

@Suite("Marcas dos conectores")
struct AppAssetsTests {
    @Test("toda marca usada pelos agentes existe no catálogo do app")
    func agentMarks() {
        for id in ["codex", "claude-code", "github-copilot", "antigravity", "opencode"] {
            let asset = ModelProviderIcon.asset(for: ConnectorID(id))
            #expect(asset.flatMap { AppAssets.bundle.image(forResource: $0) } != nil, "\(id)")
        }
        for name in ["ChatGPTModelMark", "ClaudeDesktopMark", "CopilotDesktopMark", "AzureDevOpsMark", "WorkstationMark"] {
            #expect(AppAssets.bundle.image(forResource: name) != nil, "\(name)")
        }
    }
}
