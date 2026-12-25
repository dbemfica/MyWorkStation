import Foundation
import Testing
import Domain
import Application
@testable import Adapters

@Suite("Imagens, comandos e fork via ACP")
struct ACPFeaturesTests {
    private let locator = ExecutableLocator(isExecutable: { $0.hasPrefix("/mock/") }, loginShellPath: { nil }, processPath: "/mock", home: "/mock")
    private static let modes: JSONValue = [["id": "mode", "category": "mode", "currentValue": "default", "options": [["value": "default"]]]]

    private func server(fork: Bool = true) -> FakeLineTransport {
        let transport = FakeLineTransport()
        let session: JSONValue = fork ? ["fork": [:]] : [:]
        transport.on("initialize", result: ["protocolVersion": 1, "agentCapabilities": ["loadSession": true, "sessionCapabilities": session]])
        transport.on("session/new", result: ["sessionId": "s1", "configOptions": Self.modes])
        transport.on("session/fork", result: ["sessionId": "s2", "configOptions": Self.modes])
        transport.on("session/prompt", result: ["stopReason": "end_turn"])
        return transport
    }

    private func agent(_ cli: AgentCLI, _ transport: FakeLineTransport) -> ACPAgentConnector {
        ACPAgentConnector(cli, locator: locator, runner: RecordingCommandRunner(), transportFactory: { _, _, _ in transport }, openTerminal: { _ in })
    }

    private func copilot(_ transport: FakeLineTransport) -> GitHubCopilotConnector {
        GitHubCopilotConnector(locator: locator, transportFactory: { _, _, _ in transport }, openTerminal: { _ in })
    }

    private func run(_ agent: any AgentRuntimePort, _ change: (inout AgentTurnRequest) -> Void = { _ in }) async throws -> [AgentEvent] {
        var request = AgentTurnRequest(sessionID: SessionID(), providerSessionRef: nil, text: "Oi",
                                       selection: AgentSelection(providerID: agent.providerID, modelID: ""),
                                       context: [], workingDirectory: "/synthetic")
        change(&request)
        var events: [AgentEvent] = []
        for try await event in agent.startTurn(request) { events.append(event) }
        return events
    }

    private func prompt(_ transport: FakeLineTransport) -> [JSONValue]? { transport.sent("session/prompt").last?["params"]?["prompt"]?.array }

    // MARK: Capacidades

    @Test func eachAgentDeclaresOnlyWhatItsCLIOffers() {
        let copilot = copilot(server()).runtimeCapabilities
        let antigravity = agent(.antigravity, server()).runtimeCapabilities, openCode = agent(.openCode, server()).runtimeCapabilities
        for caps in [copilot, antigravity, openCode] { #expect(caps.imageAttachments && caps.compact && caps.commands) }
        #expect(!copilot.goal && !copilot.fork)
        #expect(antigravity.goal && antigravity.fork && !antigravity.goalPause)
        #expect(openCode.goal && openCode.fork && openCode.goalPause)
    }

    // MARK: Imagens

    @Test func imagesGoAsProtocolBlocks() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("acp-\(UUID().uuidString).png")
        try Data([1, 2, 3]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let transport = server()
        _ = try await run(copilot(transport)) { $0.attachments = [.image(path: file.path, name: "a.png", mediaType: "image/png", byteCount: 3)] }
        #expect(prompt(transport)?.last == ["type": "image", "mimeType": "image/png", "data": "AQID"])
        #expect(prompt(transport)?.count == 2)
    }

    @Test func missingImageIsToldToTheAgent() async throws {
        let transport = server()
        _ = try await run(copilot(transport)) { $0.attachments = [.image(path: "/nao/existe.png", name: "a.png", mediaType: "image/png", byteCount: 3)] }
        #expect(prompt(transport)?.count == 1)
        #expect(prompt(transport)?.first?["text"]?.string?.contains("a.png") == true)
    }

    // MARK: Comandos

    @Test func nativeCommandsGoAloneInThePrompt() async throws {
        let transport = server()
        _ = try await run(agent(.openCode, transport)) { $0.command = .compact }
        #expect(prompt(transport) == [["type": "text", "text": "/compact"]])
        let goal = server()
        _ = try await run(agent(.openCode, goal)) { $0.command = .goal(.set("testes verdes")) }
        #expect(prompt(goal) == [["type": "text", "text": "/goal testes verdes"]])
    }

    /// No Antigravity o objetivo dura só o turno: ao fim dele não há objetivo ativo.
    @Test func antigravityGoalEndsWithTheTurn() async throws {
        let transport = server()
        let events = try await run(agent(.antigravity, transport)) { $0.command = .goal(.set("testes verdes")) }
        #expect(prompt(transport) == [["type": "text", "text": "/goal testes verdes"]])
        #expect(Array(events.suffix(2)) == [.goalUpdated(nil), .completed])
    }

    /// A CLI trataria "clear" como um objetivo novo.
    @Test func antigravityGoalClearDoesNotReachTheCLI() async throws {
        let transport = server()
        let events = try await run(agent(.antigravity, transport)) { $0.providerSessionRef = "s0"; $0.command = .goal(.clear) }
        #expect(transport.sent.isEmpty)
        guard case .accepted(_, "s0") = events.first else { Issue.record("turno não aceito"); return }
        #expect(Array(events.dropFirst()) == [.goalUpdated(nil), .completed])
    }

    private func commands(_ events: [AgentEvent]) -> [[String]] {
        events.compactMap { if case .sessionInfo(let info) = $0 { info.commands } else { nil } }
    }

    private static func announce(_ transport: FakeLineTransport, _ names: [String], session: String = "s1") {
        transport.notify("session/update", ["sessionId": .string(session), "update": [
            "sessionUpdate": "available_commands_update", "availableCommands": .array(names.map { ["name": .string($0), "description": "x"] })]])
    }

    /// A CLI pode anunciar os comandos logo após abrir a sessão, antes de o turno ser aceito.
    @Test func commandsAnnouncedBeforeTheTurnAreKept() async throws {
        let transport = server()
        transport.on("session/new") { _, _ in
            Self.announce(transport, ["review", "init"])
            Self.announce(transport, ["outra"], session: "filha")
            return ["sessionId": "s1", "configOptions": Self.modes]
        }
        let events = try await run(agent(.openCode, transport))
        guard case .accepted = events.first else { Issue.record("turno não aceito"); return }
        #expect(commands(events) == [["review", "init"]])
    }

    @Test func repeatedAnnouncementsArePublishedOnce() async throws {
        let transport = server()
        transport.on("session/prompt") { _, _ in
            Self.announce(transport, ["review"])
            Self.announce(transport, ["review"])
            Self.announce(transport, ["review", "init"])
            return ["stopReason": "end_turn"]
        }
        #expect(commands(try await run(agent(.openCode, transport))) == [["review"], ["review", "init"]])
    }

    /// Permissões e modelo se escolhem no app, e agendamentos não sobrevivem ao fim do processo do turno.
    @Test func commandsThatConflictWithTheAppAreHidden() async throws {
        let transport = server()
        transport.on("session/prompt") { _, _ in
            Self.announce(transport, ["review", "allow-all", "permissions", "model", "every", "after"])
            return ["stopReason": "end_turn"]
        }
        #expect(commands(try await run(copilot(transport))) == [["review"]])
    }

    // MARK: Fork

    @Test func forkOpensACopyOfTheSourceSession() async throws {
        let transport = server()
        let events = try await run(agent(.openCode, transport)) { $0.forkFromRef = "origem" }
        #expect(transport.sent("session/fork").first?["params"] == ["sessionId": "origem", "cwd": "/synthetic", "mcpServers": []])
        #expect(transport.sent("session/new").isEmpty)
        #expect(transport.sent("session/prompt").first?["params"]?["sessionId"]?.string == "s2")
        guard case .accepted(_, "s2") = events.first else { Issue.record("cópia não aberta"); return }
    }

    @Test func forkFailsWhenTheInstalledCLIDoesNotOfferIt() async throws {
        let transport = server(fork: false)
        let events = try await run(agent(.openCode, transport)) { $0.forkFromRef = "origem" }
        guard case .failed(let error)? = events.last else { Issue.record("deveria falhar"); return }
        #expect(error.code == "opencode-fork")
        #expect(transport.sent("session/prompt").isEmpty)
    }
}
