import Foundation
import Testing
import Domain
import Application
@testable import Adapters

/// O formato do formulário é testado em `ACPQuestionTests`; aqui, só o que é próprio do Copilot.
@Suite("Perguntas do Copilot")
struct CopilotQuestionTests {
    @Test func answersReachTheCLIAndTheHandshakeKeepsTheCopilotOptions() async throws {
        let transport = FakeLineTransport()
        transport.on("initialize", result: ["protocolVersion": 1])
        transport.on("session/new", result: ["sessionId": "s1"])
        transport.on("session/prompt") { _, _ in
            transport.serverRequest(id: 7, "elicitation/create", ["mode": "form", "sessionId": "s1", "message": "Qual?", "requestedSchema": [
                "type": "object", "required": ["r"], "properties": ["r": ["type": "string", "enum": ["A", "B"]]]]])
            return nil
        }
        let copilot = GitHubCopilotConnector(
            locator: ExecutableLocator(isExecutable: { $0 == "/mock/copilot" }, loginShellPath: { nil }, processPath: "/mock", home: "/mock"),
            transportFactory: { _, _, _ in transport }, openTerminal: { _ in })
        var asked = 0
        for try await event in copilot.startTurn(AgentTurnRequest(
            sessionID: SessionID(), providerSessionRef: nil, text: "Oi",
            selection: AgentSelection(providerID: copilot.providerID, modelID: "github-copilot/default"), context: [], workingDirectory: "/synthetic")) {
            guard case .questionRequested(let question) = event else { continue }
            asked += 1
            await copilot.respond(to: question, response: .answers(["r": QuestionAnswer(selected: ["B"])]))
            let id = try #require(transport.sent("session/prompt").last?["id"])
            transport.emit(["jsonrpc": "2.0", "id": id, "result": ["stopReason": "end_turn"]])
        }
        #expect(asked == 1)
        #expect(transport.sent.first { $0["id"]?.number == 7 }?["result"] == ["action": "accept", "content": ["r": "B"]])
        let capabilities = transport.sent("initialize").first?["params"]?["clientCapabilities"]
        #expect(capabilities?["elicitation"]?["form"] == [:])
        #expect(capabilities?["_meta"]?["github.com/copilot"]?["interactive"] == true)
    }
}
