import Foundation
import Testing
import Domain
import Application
@testable import Adapters

@Suite("Conteúdo e encerramento do turno no Copilot via ACP")
struct ACPPromptTests {
    private func connector(_ transport: FakeLineTransport) -> GitHubCopilotConnector {
        GitHubCopilotConnector(
            locator: ExecutableLocator(isExecutable: { $0 == "/mock/copilot" }, loginShellPath: { nil }, processPath: "/mock", home: "/mock"),
            transportFactory: { _, _, _ in transport }, openTerminal: { _ in })
    }

    private func request(_ copilot: GitHubCopilotConnector) -> AgentTurnRequest {
        AgentTurnRequest(sessionID: SessionID(), providerSessionRef: nil, text: "Oi",
                         selection: AgentSelection(providerID: copilot.providerID, modelID: "github-copilot/default"),
                         context: [], workingDirectory: "/synthetic")
    }

    private func transport() -> FakeLineTransport {
        let transport = FakeLineTransport()
        transport.on("initialize", result: ["protocolVersion": 1])
        transport.on("session/new", result: ["sessionId": "s1"])
        return transport
    }

    @Test func pastedTextAndCommentReachTheAgent() async throws {
        let transport = transport()
        transport.on("session/prompt", result: ["stopReason": "end_turn"])
        let copilot = connector(transport)
        var request = request(copilot)
        request.attachments = [.pastedText("conteúdo colado")]
        request.context = [.quote("trecho citado", comment: "meu comentário")]
        for try await _ in copilot.startTurn(request) {}
        let text = try #require(transport.sent("session/prompt").first?["params"]?["prompt"]?.array?.first?["text"]?.string)
        #expect(text.contains("conteúdo colado"))
        #expect(text.contains("> trecho citado"))
        #expect(text.contains("meu comentário"))
    }

    @Test func messagesOfTheSameTurnAreSeparated() async throws {
        let transport = transport()
        transport.on("session/prompt") { _, _ in
            for (message, text) in [("m1", "Vou "), ("m1", "ler."), ("m2", "Pronto.")] {
                transport.notify("session/update", ["sessionId": "s1", "update": [
                    "sessionUpdate": "agent_message_chunk", "messageId": .string(message), "content": ["type": "text", "text": .string(text)],
                ]])
            }
            return ["stopReason": "end_turn"]
        }
        let copilot = connector(transport)
        var text = ""
        for try await event in copilot.startTurn(request(copilot)) {
            if case .textDelta(let delta) = event { text += delta }
        }
        #expect(text == "Vou ler.\n\nPronto.")
    }

    /// O ACP exige resposta `cancelled` aos pedidos de permissão pendentes; sem ela o agente fica esperando.
    @Test func stoppingAnswersThePendingApproval() async throws {
        let transport = transport()
        transport.on("session/prompt") { _, _ in
            transport.serverRequest(id: 20, "session/request_permission", [
                "sessionId": "s1", "toolCall": ["title": "Apagar"], "options": [["optionId": "once", "kind": "allow_once"]],
            ])
            return nil
        }
        let copilot = connector(transport)
        var last: AgentEvent?
        for try await event in copilot.startTurn(request(copilot)) {
            last = event
            if case .approvalRequested(let approval) = event {
                await copilot.cancelTurn(runID: approval.runID)
                #expect(transport.sent.contains { $0["id"]?.number == 20 && $0["result"]?["outcome"]?["outcome"]?.string == "cancelled" })
                #expect(transport.sent("session/cancel").count == 1)
                let id = try #require(transport.sent("session/prompt").last?["id"])
                transport.emit(["jsonrpc": "2.0", "id": id, "result": ["stopReason": "cancelled"]])
            }
        }
        #expect(last == .cancelled)
    }
}
