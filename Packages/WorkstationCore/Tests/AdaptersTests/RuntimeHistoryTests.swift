import Foundation
import Testing
import Domain
import Application
@testable import Adapters

/// Fase 4 nos adaptadores, só com transportes simulados: pontos de retorno, rebobinar, sugestão e citação.
@Suite("Adaptadores: rebobinar, sugestão do próximo prompt e citação")
struct RuntimeHistoryTests {
    func claude(ref: String? = nil, forkFrom: String? = nil, through: String? = nil, suggestions: Bool = false) -> AgentTurnRequest {
        var r = ClaudeCodeConnectorTests.request(ref: ref)
        r.forkFromRef = forkFrom
        r.forkThroughRunID = through.map(RunID.init)
        r.promptSuggestions = suggestions
        return r
    }

    @Test func claudeRewindResumesAtTheMessageAndForks() async throws {
        let h = ClaudeCodeConnectorTests.Harness(script: ClaudeCodeConnectorTests.replyScript)
        for try await _ in h.connector.startTurn(claude(forkFrom: "sess-origem", through: "msg-7")) {}
        let args = try #require(h.spawns.first?.args)
        let at = try #require(args.firstIndex(of: "--resume-session-at"))
        #expect(args[at + 1] == "msg-7")
        #expect(args.contains("--fork-session"))
        #expect(args[try #require(args.firstIndex(of: "--resume")) + 1] == "sess-origem")
    }

    @Test func claudeReportsTheLastAssistantMessageAsCheckpoint() async throws {
        let h = ClaudeCodeConnectorTests.Harness(script: { message, t in
            guard message["type"]?.string == "user" else { return }
            t.emit(["type": "system", "subtype": "init", "session_id": "sess-1"])
            t.emit(["type": "assistant", "uuid": "a1", "parent_tool_use_id": .null, "session_id": "sess-1",
                    "message": ["content": [["type": "text", "text": "Primeiro"]]]])
            t.emit(["type": "assistant", "uuid": "sub", "parent_tool_use_id": "tool-1", "session_id": "sess-1",
                    "message": ["content": [["type": "text", "text": "subagente"]]]])
            t.emit(["type": "assistant", "uuid": "a2", "parent_tool_use_id": .null, "session_id": "sess-1",
                    "message": ["content": [["type": "text", "text": "Fim"]]]])
            t.emit(["type": "result", "subtype": "success", "is_error": false, "session_id": "sess-1"])
        })
        var events: [AgentEvent] = []
        for try await e in h.connector.startTurn(claude()) { events.append(e) }
        #expect(events.suffix(2) == [.checkpoint("a2"), .completed])
    }

    @Test func claudePromptSuggestionsAreRequestedAndReadAfterTheTurn() async throws {
        let h = ClaudeCodeConnectorTests.Harness(script: { message, t in
            guard message["type"]?.string == "user" else { return }
            t.emit(["type": "system", "subtype": "init", "session_id": "sess-1"])
            t.emit(["type": "result", "subtype": "success", "is_error": false, "session_id": "sess-1"])
            t.emit(["type": "prompt_suggestion", "suggestion": "Rode os testes", "uuid": "s1", "session_id": "sess-1"])
        })
        let request = claude(suggestions: true)
        for try await _ in h.connector.startTurn(request) {}
        let args = try #require(h.spawns.first?.args)
        #expect(args[try #require(args.firstIndex(of: "--prompt-suggestions")) + 1] == "true")
        #expect(await h.connector.promptSuggestion(sessionID: request.sessionID) == "Rode os testes")
        // Lida uma vez só.
        #expect(await h.connector.promptSuggestion(sessionID: request.sessionID, wait: .milliseconds(20)) == nil)
    }

    @Test func claudeWithoutSuggestionsDoesNotAskForThem() async throws {
        let h = ClaudeCodeConnectorTests.Harness(script: ClaudeCodeConnectorTests.replyScript)
        for try await _ in h.connector.startTurn(claude()) {}
        #expect(h.spawns.first?.args.contains("--prompt-suggestions") == false)
    }

    @Test func claudeDeclaresRewindAndSuggestions() {
        let caps = ClaudeCodeConnectorTests.Harness().connector.runtimeCapabilities
        #expect(caps.rewind && caps.promptSuggestion)
    }

    @Test func quotesAreSentAsBlockquotesWithComment() {
        var request = claude()
        request.text = "Explique"
        request.context = [.quote("Use o módulo X\ncom cuidado", comment: "por quê?")]
        let claudeText = ClaudeCodeConnector.userMessage(for: request)["message"]?["content"]?.array?.first?["text"]?.string ?? ""
        let codexText = CodexConnector.input(for: request).first?["text"]?.string ?? ""
        for text in [claudeText, codexText] {
            #expect(text.contains("> Use o módulo X\n> com cuidado"))
            #expect(text.contains("Comentário: por quê?"))
            #expect(!text.contains("Contexto anexado"))
        }
    }

    // MARK: Codex

    @Test func codexUsesTheTurnAsCheckpoint() async throws {
        let h = CodexConnectorTests.Harness()
        h.transport.on("thread/start", result: ["thread": ["id": "T1"]])
        h.transport.on("turn/start", result: ["turn": ["id": "U1", "status": "inProgress", "items": []]])
        let request = AgentTurnRequest(sessionID: SessionID(), providerSessionRef: nil, text: "x",
                                       selection: AgentSelection(providerID: ConnectorID("codex"), modelID: "gpt-5.5"),
                                       context: [], workingDirectory: nil)
        let stream = h.connector.startTurn(request)
        let collector = Task { var all: [AgentEvent] = []; for try await e in stream { all.append(e) }; return all }
        await h.transport.waitFor("turn/start")
        h.transport.notify("turn/completed", ["threadId": "T1", "turn": ["id": "U1", "status": "completed", "items": []]])
        let events = try await collector.value
        // O id do turno já é o ponto de retorno: nenhum evento a mais no fluxo.
        #expect(events.last == .completed)
        #expect(h.connector.runtimeCapabilities.turnIsCheckpoint)
        #expect(h.connector.runtimeCapabilities.rewind)
        #expect(!h.connector.runtimeCapabilities.promptSuggestion)
    }

    // MARK: Simulado

    @Test func simulatedAgentReportsCheckpointsAndSuggests() async throws {
        let agent = SimulatedAgentConnector()
        #expect(agent.runtimeCapabilities.rewind && agent.runtimeCapabilities.promptSuggestion)
        var request = AgentTurnRequest(sessionID: SessionID(), providerSessionRef: nil, text: "Olá",
                                       selection: AgentSelection(providerID: agent.providerID, modelID: "sim-rapido"),
                                       context: [], workingDirectory: nil)
        request.promptSuggestions = true
        var events: [AgentEvent] = []
        for try await e in agent.startTurn(request) { events.append(e) }
        #expect(events.contains { if case .checkpoint = $0 { true } else { false } })
        #expect(await agent.promptSuggestion(sessionID: request.sessionID) == "Explique o que mudou")
    }
}
