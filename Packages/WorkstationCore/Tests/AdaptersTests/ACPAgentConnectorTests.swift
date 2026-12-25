import Foundation
import Testing
import Domain
import Application
@testable import Adapters

@Suite("Antigravity e OpenCode via ACP")
struct ACPAgentConnectorTests {
    private static let agents = [AgentCLI.antigravity, .openCode]

    private func connector(_ cli: AgentCLI, _ transport: FakeLineTransport, runner: any CommandRunning = RecordingCommandRunner(),
                           openTerminal: @escaping @Sendable ([String]) -> Void = { _ in }) -> ACPAgentConnector {
        let path = "/mock/" + cli.executable
        return ACPAgentConnector(
            cli, locator: ExecutableLocator(isExecutable: { $0 == path }, loginShellPath: { nil }, processPath: "/mock", home: "/mock"),
            runner: runner,
            transportFactory: { executable, arguments, directory in
                #expect(executable == path)
                #expect(arguments == ["acp"])
                #expect(directory == "/synthetic")
                return transport
            }, openTerminal: openTerminal)
    }

    private func transport() -> FakeLineTransport {
        let transport = FakeLineTransport()
        transport.on("initialize", result: ["protocolVersion": 1, "agentCapabilities": ["loadSession": true]])
        transport.on("session/new", result: ["sessionId": "s1", "configOptions": [["id": "model", "category": "model", "currentValue": "outro"]]])
        return transport
    }

    private func request(_ agent: ACPAgentConnector, ref: String? = nil) async throws -> AgentTurnRequest {
        AgentTurnRequest(sessionID: SessionID(), providerSessionRef: ref, text: "Oi",
                         selection: AgentSelection(providerID: agent.providerID, modelID: "\(agent.providerID.rawValue)/default"),
                         context: [], workingDirectory: "/synthetic")
    }

    private func finish(_ transport: FakeLineTransport, _ reason: String) throws {
        let id = try #require(transport.sent("session/prompt").last?["id"])
        transport.emit(["jsonrpc": "2.0", "id": id, "result": ["stopReason": .string(reason)]])
    }

    private func chunk(_ transport: FakeLineTransport, session: String = "s1", _ text: String) {
        transport.notify("session/update", ["sessionId": .string(session), "update": [
            "sessionUpdate": "agent_message_chunk", "messageId": "m1", "content": ["type": "text", "text": .string(text)],
        ]])
    }

    @Test(arguments: agents)
    func streamsTextBeforeTheTurnEnds(_ cli: AgentCLI) async throws {
        let transport = transport()
        transport.on("session/prompt") { _, _ in
            chunk(transport, "Olá")
            return nil
        }
        let agent = connector(cli, transport)
        var events: [AgentEvent] = []
        for try await event in agent.startTurn(try await request(agent)) {
            events.append(event)
            // O turno só termina depois de o texto parcial ter chegado.
            if event == .textDelta("Olá") { try finish(transport, "end_turn") }
        }
        guard case .accepted(_, "s1") = events.first else { Issue.record("Turno não aceito"); return }
        #expect(Array(events.dropFirst()) == [.textDelta("Olá"), .completed])
        // Sem escolha no app, vale o modelo configurado na CLI.
        #expect(transport.sent("session/set_config_option").isEmpty)
    }

    @Test(arguments: agents)
    func stopsDuringTheReply(_ cli: AgentCLI) async throws {
        let transport = transport()
        transport.on("session/prompt") { _, _ in nil }
        let agent = connector(cli, transport)
        var last: AgentEvent?
        for try await event in agent.startTurn(try await request(agent)) {
            last = event
            if case .accepted(let runID, _) = event {
                await transport.waitFor("session/prompt")
                await agent.cancelTurn(runID: runID)
                #expect(transport.sent("session/cancel").first?["params"]?["sessionId"]?.string == "s1")
                try finish(transport, "cancelled")
            }
        }
        #expect(last == .cancelled)
    }

    @Test(arguments: agents, [ApprovalDecision.approve, .decline])
    func forwardsApprovals(_ cli: AgentCLI, _ decision: ApprovalDecision) async throws {
        let transport = transport()
        transport.on("session/prompt") { _, _ in
            transport.serverRequest(id: 7, "session/request_permission", [
                "sessionId": "s1", "toolCall": ["title": "Rodar comando", "rawInput": ["CommandLine": "ls"]],
                "options": [["optionId": "allow", "kind": "allow_once"], ["optionId": "deny", "kind": "reject_once"]],
            ])
            return nil
        }
        let agent = connector(cli, transport)
        var approvals: [ApprovalRequest] = []
        for try await event in agent.startTurn(try await request(agent)) {
            guard case .approvalRequested(let approval) = event else { continue }
            approvals.append(approval)
            await agent.respond(to: approval, decision: decision)
            try finish(transport, "end_turn")
        }
        #expect(approvals.map(\.summary) == ["Rodar comando"])
        #expect(approvals.first?.detail == "ls")
        let reply = transport.sent.first { $0["id"]?.number == 7 && $0["method"] == nil }
        #expect(reply?["result"]?["outcome"]?["optionId"]?.string == (decision == .approve ? "allow" : "deny"))
    }

    @Test(arguments: agents)
    func pastedTextAndFilesReachTheAgent(_ cli: AgentCLI) async throws {
        let transport = transport()
        transport.on("session/prompt", result: ["stopReason": "end_turn"])
        let agent = connector(cli, transport)
        var request = try await request(agent)
        request.attachments = [.pastedText("conteúdo colado")]
        request.context = [ContextItem(kind: .file, source: nil, title: "a.swift", externalID: "/synthetic/a.swift", scope: nil)]
        for try await _ in agent.startTurn(request) {}
        let text = try #require(transport.sent("session/prompt").first?["params"]?["prompt"]?.array?.first?["text"]?.string)
        #expect(text.contains("conteúdo colado"))
        #expect(text.contains("/synthetic/a.swift"))
    }

    @Test(arguments: agents)
    func resumesWithoutRepeatingTheHistory(_ cli: AgentCLI) async throws {
        let transport = transport()
        transport.on("session/load") { _, _ in
            chunk(transport, session: "salva", "Resposta antiga")
            return [:]
        }
        transport.on("session/prompt", result: ["stopReason": "end_turn"])
        let agent = connector(cli, transport)
        var events: [AgentEvent] = []
        for try await event in agent.startTurn(try await request(agent, ref: "salva")) { events.append(event) }
        #expect(transport.sent("session/load").first?["params"]?["sessionId"]?.string == "salva")
        #expect(transport.sent("session/new").isEmpty)
        #expect(!events.contains(.textDelta("Resposta antiga")))
        #expect(events.last == .completed)
    }

    @Test(arguments: agents)
    func disconnectingEndsTheTurn(_ cli: AgentCLI) async throws {
        let transport = transport()
        transport.on("session/prompt") { _, _ in nil }
        let agent = connector(cli, transport)
        var last: AgentEvent?
        for try await event in agent.startTurn(try await request(agent)) {
            last = event
            if case .accepted = event {
                await transport.waitFor("session/prompt")
                #expect(await agent.disconnect() == .disconnected)
            }
        }
        #expect(last == .cancelled)
    }

    @Test func loginAndUsageStillComeFromTheCLI() async throws {
        let google = RecordingCommandRunner()
        google.on(["login", "--status"], exit: 1)
        let agy = connector(.antigravity, transport(), runner: google) { #expect($0 == ["/mock/agy", "login"]) }
        #expect(await agy.connect() == .loginRequired)
        #expect(agy.runtimeCapabilities.usageLimits)

        let stats = RecordingCommandRunner()
        stats.on(["stats", "--json", "--days", "30"], stdout: #"{"tokens":{"input":1}}"#)
        stats.on(["stats", "--json", "--all"], stdout: #"{"tokens":{"input":2}}"#)
        let openCode = connector(.openCode, transport(), runner: stats)
        #expect(await openCode.accountTokens()?.map(\.tokens) == [1, 2])
    }
}
