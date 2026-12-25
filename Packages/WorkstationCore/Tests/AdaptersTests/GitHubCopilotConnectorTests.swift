import Foundation
import Testing
import Domain
import Application
@testable import Adapters

@Suite("GitHub Copilot CLI via ACP")
struct GitHubCopilotConnectorTests {
    private static let executable = "/opt/homebrew/bin/copilot"

    private func connector(_ transport: FakeLineTransport, openTerminal: @escaping @Sendable ([String]) -> Void = { _ in }) -> GitHubCopilotConnector {
        GitHubCopilotConnector(
            locator: ExecutableLocator(isExecutable: { $0 == Self.executable }, loginShellPath: { nil }, processPath: "", home: "/x"),
            transportFactory: { path, args, _ in
                #expect(path == Self.executable)
                #expect(args == ["--acp", "--stdio", "--no-auto-update"])
                return transport
            },
            openTerminal: openTerminal
        )
    }

    @Test func unauthenticatedCLIReportsLoginRequired() async {
        let transport = FakeLineTransport()
        transport.on("initialize", result: ["protocolVersion": 1])
        transport.on("session/new") { _, _ in
            let id = transport.sent("session/new").last?["id"] ?? .null
            transport.emit(["jsonrpc": "2.0", "id": id, "error": ["code": -32000, "message": "Authentication required"]])
            return nil
        }

        let copilot = connector(transport)
        #expect(await copilot.currentState() == .loginRequired)
        #expect(transport.sent("authenticate").isEmpty)
        #expect(copilot.descriptor.navigation == .none)
        #expect(copilot.providerID == ConnectorID("github-copilot"))
    }

    @Test func catalogsModelsFromTheCLISession() async throws {
        let transport = FakeLineTransport()
        transport.on("initialize", result: ["protocolVersion": 1, "agentInfo": ["version": "1.0.128"]])
        transport.on("session/new", result: [
            "sessionId": "probe",
            "configOptions": [["id": "model", "category": "model", "currentValue": "auto",
                               "options": [["value": "auto", "name": "Auto"], ["value": "other", "name": "Other"]]]],
        ])
        let copilot = connector(transport)
        #expect(await copilot.testConnection().details?.toolVersion == "1.0.128")
        let models = try await copilot.availableModels()
        #expect(models.map(\.id) == ["github-copilot/auto", "github-copilot/other"])
        #expect(models.first?.isDefault == true)
        #expect(transport.sent("session/new").count == 1)
        #expect(transport.sent("session/prompt").isEmpty)
    }

    @Test func resumesSessionAndStreamsTextAfterExplicitApproval() async throws {
        let transport = FakeLineTransport()
        transport.on("initialize", result: ["protocolVersion": 1, "agentCapabilities": ["loadSession": true]])
        transport.on("session/load", result: [
            "configOptions": [["id": "model", "category": "model", "currentValue": "auto"]],
        ])
        transport.on("session/set_config_option", result: [:])
        transport.on("session/prompt") { _, _ in
            transport.serverRequest(id: 20, "session/request_permission", [
                "sessionId": "saved",
                "toolCall": ["title": "Consultar arquivo"],
                "options": [["optionId": "once", "kind": "allow_once"], ["optionId": "always", "kind": "allow_always"]],
            ])
            return nil
        }

        let copilot = connector(transport)
        let request = AgentTurnRequest(sessionID: SessionID(), providerSessionRef: "saved", text: "Oi",
                                       selection: AgentSelection(providerID: copilot.providerID, modelID: "github-copilot/other"),
                                       context: [], workingDirectory: "/tmp")
        var events: [AgentEvent] = []
        for try await event in copilot.startTurn(request) {
            events.append(event)
            if case .approvalRequested(let approval) = event {
                #expect(approval.allowsSessionApproval == false)
                await copilot.respond(to: approval, decision: .approve)
                #expect(transport.sent.last?["result"]?["outcome"]?["optionId"]?.string == "once")
                transport.notify("session/update", ["sessionId": "saved", "update": [
                    "sessionUpdate": "agent_message_chunk", "content": ["type": "text", "text": "Olá"],
                ]])
                let id = try #require(transport.sent("session/prompt").last?["id"])
                transport.emit(["jsonrpc": "2.0", "id": id, "result": ["stopReason": "end_turn"]])
            }
        }

        guard case .accepted(_, "saved") = events.first else { Issue.record("Sessão não retomada"); return }
        #expect(transport.sent("session/load").first?["params"]?["cwd"]?.string == "/tmp")
        #expect(transport.sent("session/set_config_option").first?["params"]?["value"]?.string == "other")
        #expect(Array(events.suffix(2)) == [.textDelta("Olá"), .completed])
    }

    @Test func usesSavedLoginWithoutInjectedProviders() {
        let env = GitHubCopilotConnector.environment([
            "HOME": "/x", "COPILOT_GITHUB_TOKEN": "secret", "GH_TOKEN": "secret",
            "COPILOT_PROVIDER_API_KEY_COMMAND": "external-command", "COPILOT_ALLOW_ALL": "1",
        ])
        #expect(env == ["HOME": "/x", "COPILOT_PROVIDERS_CONFIG": "/dev/null"])
    }
}
