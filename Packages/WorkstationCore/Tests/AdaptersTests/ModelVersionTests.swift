import Foundation
import Testing
import Domain
import Application
@testable import Adapters

/// O seletor mostra o nome do modelo como a CLI o informa, com a versão, em todos os agentes e em toda conta.
@Suite("Versão no nome dos modelos")
struct ModelVersionTests {
    private func locator(_ name: String) -> ExecutableLocator {
        ExecutableLocator(isExecutable: { $0 == "/mock/" + name }, loginShellPath: { nil }, processPath: "/mock", home: "/mock")
    }

    private func acp(_ names: [String]) -> FakeLineTransport {
        let transport = FakeLineTransport()
        transport.on("initialize", result: ["protocolVersion": 1, "agentInfo": ["version": "9.9.9"], "agentCapabilities": ["loadSession": true]])
        let session: JSONValue = ["sessionId": "s1", "configOptions": [[
            "id": "model", "category": "model", "currentValue": .string(names[0]),
            "options": .array(names.map { ["value": .string($0), "name": .string($0)] }),
        ]]]
        transport.on("session/new", result: session)
        transport.on("session/set_config_option", result: session)
        return transport
    }

    private func names(_ runtime: any AgentRuntimePort) async throws -> [String] {
        let result = await AgentCatalog().load(accounts: [(AgentAccountRef(runtime.providerID, .main), runtime),
                                                          (AgentAccountRef(runtime.providerID, AccountID("b")), runtime)], unavailable: [:])
        let main = result.models.filter { $0.accountID == .main }.map(\.displayName)
        #expect(result.models.filter { $0.accountID != .main }.map(\.displayName) == main)
        return main
    }

    @Test func claude() async throws {
        #expect(try await names(ClaudeCodeConnectorTests.Harness().connector) == ["Opus 5.5", "Sonnet 5.5"])
    }

    @Test func codex() async throws {
        #expect(try await names(CodexConnectorTests.Harness().connector) == ["GPT-5.5", "GPT-5.5 Mini"])
    }

    @Test func copilot() async throws {
        #expect(try await names(GitHubCopilotConnector(locator: locator("copilot"), transportFactory: { _, _, _ in acp(["GPT-5.5", "Claude Sonnet 5.5"]) },
                                                       openTerminal: { _ in }))
            == ["GPT-5.5", "Claude Sonnet 5.5"])
    }

    @Test func antigravityAndOpenCode() async throws {
        #expect(try await names(ACPAgentConnector(.antigravity, locator: locator(AgentCLI.antigravity.executable), runner: RecordingCommandRunner(),
                                                  transportFactory: { _, _, _ in acp(["Gemini 3.5 Pro"]) }, openTerminal: { _ in })) == ["Gemini 3.5 Pro"])
        #expect(try await names(ACPAgentConnector(.openCode, locator: locator(AgentCLI.openCode.executable), runner: RecordingCommandRunner(),
                                                  transportFactory: { _, _, _ in acp(["OpenRouter / Modelo 4.2"]) }, openTerminal: { _ in })) == ["Modelo 4.2"])
    }
}
