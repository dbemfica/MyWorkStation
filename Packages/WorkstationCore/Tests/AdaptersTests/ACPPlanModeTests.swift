import Foundation
import Testing
import Domain
import Application
@testable import Adapters

/// Modo de planejamento via ACP. As amostras são sintéticas, no formato gravado de cada CLI
/// (Copilot 1.0.129, OpenCode 2.6.6 e Antigravity 1.6.2).
@Suite("Modo de planejamento via ACP", .timeLimit(.minutes(1)))
struct ACPPlanModeTests {
    enum Agent: String, CaseIterable, Sendable {
        case copilot, openCode, antigravity

        var plan: String { self == .copilot ? "https://agentclientprotocol.com/protocol/session-modes#plan" : "plan" }
        var normal: String {
            switch self {
            case .copilot: "https://agentclientprotocol.com/protocol/session-modes#agent"
            case .openCode: "build"
            case .antigravity: "default"
            }
        }
        /// Arquivo em que a CLI guarda o plano, fora do projeto.
        var document: String { self == .copilot ? "/mock/state/s1/plan.md" : "/mock/brain/s1/implementation_plan.md" }
    }

    /// CLI simulada, com o modo numa opção da sessão.
    final class FakeCLI: @unchecked Sendable {
        let transport = FakeLineTransport()
        private let lock = NSLock()
        private var values: [String: String]
        private var _launches: [(arguments: [String], environment: [String: String])] = []
        var launches: [(arguments: [String], environment: [String: String])] { lock.withLock { _launches } }
        private let agent: Agent
        private let modes: [String]

        /// `updates` chegam durante o turno; com `permission`, o turno só termina depois da resposta ao pedido.
        init(_ agent: Agent, mode: String? = nil, permissions: String = "off", modes: [String]? = nil, updates: [JSONValue] = [], permission: JSONValue? = nil) {
            self.agent = agent
            self.modes = modes ?? [agent.normal, agent.plan, "accept-edits", "auto"]
            values = ["mode": mode ?? agent.normal, "allow_all": permissions]
            transport.on("initialize", result: ["protocolVersion": 1, "agentCapabilities": ["loadSession": true]])
            transport.on("session/new") { [unowned self] _, _ in options(["sessionId": "s1"]) }
            transport.on("session/load") { [unowned self] _, _ in options() }
            transport.on("session/set_config_option") { [unowned self] _, params in
                lock.withLock { values[params["configId"]?.string ?? ""] = params["value"]?.string }
                return options()
            }
            transport.on("session/prompt") { [unowned self] _, _ in
                for update in updates { transport.notify("session/update", ["sessionId": "s1", "update": update]) }
                guard let permission else { return ["stopReason": "end_turn"] }
                transport.serverRequest(id: 7, "session/request_permission", permission)
                return nil
            }
        }

        private func options(_ extra: [String: JSONValue] = [:]) -> JSONValue {
            func option(_ id: String, _ category: String, _ choices: [String]) -> JSONValue {
                ["id": .string(id), "category": .string(category), "currentValue": .string(lock.withLock { values[id] ?? "" }),
                 "options": .array(choices.map { ["value": .string($0), "name": .string($0)] })]
            }
            var list = [option("mode", "mode", modes)]
            if agent == .copilot { list.append(option("allow_all", "permissions", ["off", "auto", "on"])) }
            return .object(extra.merging(["configOptions": .array(list)]) { $1 })
        }

        func launch(_ arguments: [String], _ environment: [String: String]) { lock.withLock { _launches.append((arguments, environment)) } }

        /// Resposta do app ao pedido de permissão.
        var decision: String? { transport.sent.first { $0["id"]?.number == 7 && $0["result"] != nil }?["result"]?["outcome"]?["optionId"]?.string }

        func endTurn() {
            let id = transport.sent("session/prompt").last?["id"] ?? .null
            transport.emit(["jsonrpc": "2.0", "id": id, "result": ["stopReason": "end_turn"]])
        }

        var changes: [String] {
            transport.sent("session/set_config_option").map { "\($0["params"]?["configId"]?.string ?? "")=\($0["params"]?["value"]?.string ?? "")" }
        }
    }

    private func runtime(_ agent: Agent, _ cli: FakeCLI) -> any AgentRuntimePort {
        let name = switch agent { case .copilot: "copilot"; case .openCode: AgentCLI.openCode.executable; case .antigravity: AgentCLI.antigravity.executable }
        let locator = ExecutableLocator(isExecutable: { $0 == "/mock/" + name }, loginShellPath: { nil }, processPath: "/mock", home: "/mock")
        if agent == .copilot {
            return GitHubCopilotConnector(locator: locator, transportFactory: { _, arguments, _ in
                cli.launch(arguments, [:])
                return cli.transport
            }, openTerminal: { _ in })
        }
        return ACPAgentConnector(agent == .openCode ? .openCode : .antigravity, locator: locator, runner: RecordingCommandRunner(),
                                 launch: { _, arguments, _, environment in
            cli.launch(arguments, environment)
            return cli.transport
        }, openTerminal: { _ in })
    }

    private func turn(_ agent: Agent, _ cli: FakeCLI, planning: Bool = true, mode: PermissionMode = .supervised, ref: String? = nil,
                      command: AgentCommand? = nil) async throws -> [AgentEvent] {
        let runtime = runtime(agent, cli)
        var request = AgentTurnRequest(
            sessionID: SessionID(), providerSessionRef: ref, text: "Planeje",
            selection: AgentSelection(providerID: runtime.providerID, modelID: "\(runtime.providerID.rawValue)/default"),
            context: [], workingDirectory: "/synthetic", permissionMode: mode)
        request.isPlanning = planning
        request.command = command
        var events: [AgentEvent] = []
        for try await event in runtime.startTurn(request) { events.append(event) }
        return events
    }

    private func plans(_ events: [AgentEvent]) -> [String] {
        events.compactMap { if case .planProposed(let text) = $0 { text } else { nil } }
    }

    private func reply(_ text: String) -> JSONValue {
        ["sessionUpdate": "agent_message_chunk", "messageId": .string("m-" + text.prefix(3)), "content": ["type": "text", "text": .string(text)]]
    }

    private func edit(_ path: String, _ text: String, status: String = "completed", id: String = "e1") -> JSONValue {
        ["sessionUpdate": "tool_call", "toolCallId": .string(id), "kind": "edit", "status": .string(status), "title": "Editar",
         "content": [["type": "diff", "path": .string(path), "newText": .string(text)]]]
    }

    private let read: JSONValue = ["sessionUpdate": "tool_call", "toolCallId": "r1", "kind": "read", "status": "completed", "title": "Ler"]

    private func permission(kind: String, path: String?) -> JSONValue {
        ["sessionId": "s1", "toolCall": ["toolCallId": "p1", "kind": .string(kind), "title": "Pedido",
                                         "locations": path.map { [["path": .string($0)]] } ?? []],
         "options": [["kind": "allow_once", "optionId": "sim"], ["kind": "reject_once", "optionId": "nao"]]]
    }

    // MARK: Modo

    @Test(arguments: Agent.allCases)
    func planningUsesTheNativeModeWithoutBroaderPermissions(_ agent: Agent) async throws {
        for mode in PermissionMode.allCases {
            let cli = FakeCLI(agent), baseline = FakeCLI(agent)
            let events = try await turn(agent, cli, mode: mode)
            _ = try await turn(agent, baseline, planning: false)
            #expect(events.last == .completed)
            #expect(cli.changes == ["mode=\(agent.plan)"])
            // Abre como no Supervisionado: sem os argumentos nem as regras de um modo mais livre.
            #expect(cli.launches.map(\.arguments) == baseline.launches.map(\.arguments))
            if agent != .openCode { #expect(cli.launches.map(\.environment) == baseline.launches.map(\.environment)) }
        }
    }

    /// Recusar um pedido cancela o turno do OpenCode. Com a edição negada por regra, o modelo recebe o erro e segue até o plano.
    @Test func openCodeDeniesEditsByRuleWhilePlanning() async throws {
        for mode in PermissionMode.allCases {
            let cli = FakeCLI(.openCode)
            _ = try await turn(.openCode, cli, mode: mode)
            let text = try #require(cli.launches.last?.environment[OpenCodePermissions.variable])
            let rules = try JSONValue.parse(Data(text.utf8))["agents"]?["plan"]?["permissions"]?.array
            #expect(rules?.first == ["action": "shell", "resource": "*", "effect": "ask"])
            #expect(rules?.last == ["action": "edit", "resource": "*", "effect": "deny"])
        }
    }

    /// A negação vem depois até do que o usuário liberou.
    @Test func openCodeDenialBeatsTheUserConfiguration() throws {
        let sources = #"[{"path":"/home/eu/.config/opencode/opencode.json","info":{"agents":{"plan":{"permissions":[{"action":"edit","resource":"*","effect":"allow"}]}}}}]"#
        let text = try #require(OpenCodePermissions.content(mode: .supervised, planning: true, sources: sources, home: "/home/eu"))
        let rules = try JSONValue.parse(Data(text.utf8))["agents"]?["plan"]?["permissions"]?.array
        #expect(rules?.suffix(2) == [["action": "edit", "resource": "*", "effect": "allow"], ["action": "edit", "resource": "*", "effect": "deny"]])
    }

    /// O Copilot guarda a permissão à parte: "acesso total" de um turno anterior não vale ao planejar.
    @Test func copilotDropsFullAccessWhilePlanning() async throws {
        let cli = FakeCLI(.copilot, permissions: "on")
        _ = try await turn(.copilot, cli, mode: .fullAccess, ref: "s1")
        #expect(cli.changes == ["allow_all=off", "mode=\(Agent.copilot.plan)"])
    }

    @Test(arguments: Agent.allCases)
    func resumedSessionLeavesPlanMode(_ agent: Agent) async throws {
        let cli = FakeCLI(agent, mode: agent.plan)
        _ = try await turn(agent, cli, planning: false, ref: "s1")
        #expect(cli.changes == ["mode=\(agent.normal)"])
    }

    @Test(arguments: [Agent.copilot, .openCode])
    func ordinaryTurnsLeaveOtherModesAlone(_ agent: Agent) async throws {
        let cli = FakeCLI(agent, mode: "personalizado")
        _ = try await turn(agent, cli, planning: false)
        #expect(cli.changes.isEmpty)
    }

    /// Sem o modo, o agente poderia editar: o turno falha antes do pedido.
    @Test(arguments: Agent.allCases)
    func missingPlanModeFailsBeforeThePrompt(_ agent: Agent) async throws {
        let cli = FakeCLI(agent, modes: [agent.normal])
        guard case .failed(let error) = try await turn(agent, cli).last else { Issue.record("O turno deveria falhar"); return }
        #expect(error.code.hasSuffix("-plan"))
        #expect(cli.transport.sent("session/prompt").isEmpty)
    }

    // MARK: Plano

    @Test(arguments: [Agent.copilot, .antigravity])
    func planComesFromTheAgentsOwnFile(_ agent: Agent) async throws {
        let cli = FakeCLI(agent, updates: [
            reply("Vou ler."), read, edit(agent.document, "Rascunho"), edit(agent.document, "1. Ler\n2. Mudar\n", id: "e2"), reply("Plano salvo."),
        ])
        let events = try await turn(agent, cli)
        #expect(plans(events) == ["1. Ler\n2. Mudar"])
        #expect(events.last == .completed)
    }

    /// Uma pergunta respondida, um plano que falhou ao salvar ou um arquivo do projeto não são um plano.
    @Test(arguments: [Agent.copilot, .antigravity])
    func noPlanFileMeansNoProposal(_ agent: Agent) async throws {
        let name = (agent.document as NSString).lastPathComponent
        let cli = FakeCLI(agent, updates: [
            edit(agent.document, "Falhou", status: "failed"), edit("/synthetic/\(name)", "Do projeto", id: "e2"), reply("O passo 1 é ler."),
        ])
        #expect(plans(try await turn(agent, cli)).isEmpty)
    }

    @Test func openCodePlanIsTheReplyAfterTheLastAction() async throws {
        let cli = FakeCLI(.openCode, updates: [reply("Vou ler."), read, reply("1. Ler\n"), reply("1. Ler\n"), reply("2. Mudar\n")])
        #expect(plans(try await turn(.openCode, cli)) == ["1. Ler\n1. Ler\n\n\n2. Mudar"])
        let silent = FakeCLI(.openCode, updates: [reply("Vou ler."), read])
        #expect(plans(try await turn(.openCode, silent)).isEmpty)
    }

    @Test(arguments: Agent.allCases)
    func onlyPlanningTurnsPropose(_ agent: Agent) async throws {
        let updates = [edit(agent.document, "1. Ler"), reply("1. Ler")]
        #expect(plans(try await turn(agent, FakeCLI(agent, updates: updates), planning: false)).isEmpty)
        #expect(plans(try await turn(agent, FakeCLI(agent, updates: updates), command: .compact)).isEmpty)
    }

    // MARK: Edições

    /// O Antigravity edita durante o planejamento quando o pedido é aprovado.
    @Test(arguments: Agent.allCases, ["edit", "delete", "move"])
    func editsAreDeclinedWithoutAskingWhilePlanning(_ agent: Agent, _ kind: String) async throws {
        for path in ["/synthetic/soma.py", nil] {
            let cli = FakeCLI(agent, permission: permission(kind: kind, path: path))
            let finish = Task {
                while cli.decision == nil { try await Task.sleep(for: .milliseconds(2)) }
                cli.endTurn()
            }
            let events = try await turn(agent, cli)
            try await finish.value
            #expect(cli.decision == "nao")
            #expect(!events.contains { if case .approvalRequested = $0 { true } else { false } })
        }
    }

    @Test(arguments: [("execute", nil), ("edit", "/mock/brain/s1/implementation_plan.md")] as [(String, String?)])
    func otherRequestsStillAskTheUser(_ kind: String, _ path: String?) async throws {
        let cli = FakeCLI(.antigravity, permission: permission(kind: kind, path: path))
        let agent = runtime(.antigravity, cli)
        var request = AgentTurnRequest(sessionID: SessionID(), providerSessionRef: nil, text: "Planeje",
                                       selection: AgentSelection(providerID: agent.providerID, modelID: "antigravity/default"),
                                       context: [], workingDirectory: "/synthetic")
        request.isPlanning = true
        var asked = false
        for try await event in agent.startTurn(request) {
            guard case .approvalRequested(let approval) = event else { continue }
            asked = true
            await agent.respond(to: approval, decision: .approve)
            cli.endTurn()
        }
        #expect(asked)
        #expect(cli.decision == "sim")
    }

    @Test(arguments: Agent.allCases)
    func allDeclarePlanMode(_ agent: Agent) {
        #expect(runtime(agent, FakeCLI(agent)).runtimeCapabilities.planMode)
    }
}
