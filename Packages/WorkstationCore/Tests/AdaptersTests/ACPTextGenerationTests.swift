import Foundation
import Testing
import Domain
import Application
@testable import Adapters

@Suite("Textos auxiliares via ACP")
struct ACPTextGenerationTests {
    private struct Launch { var arguments: [String]; var directory: String; var environment: [String: String]; var isEmptyFolder: Bool }
    private final class Launches: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [Launch] = []
        var last: Launch? { lock.withLock { items.last } }
        func add(_ arguments: [String], _ directory: String, _ environment: [String: String]) {
            let empty = (try? FileManager.default.contentsOfDirectory(atPath: directory))?.isEmpty == true
            lock.withLock { items.append(Launch(arguments: arguments, directory: directory, environment: environment, isEmptyFolder: empty)) }
        }
    }

    private let locator = ExecutableLocator(isExecutable: { $0.hasPrefix("/mock/") }, loginShellPath: { nil }, processPath: "/mock", home: "/mock")

    private func server(reply: [String] = ["título ", "curto"], delete: Bool = false) -> FakeLineTransport {
        let transport = FakeLineTransport()
        let session: JSONValue = delete ? ["delete": [:]] : [:]
        transport.on("initialize", result: ["protocolVersion": 1, "agentCapabilities": ["sessionCapabilities": session]])
        transport.on("session/new", result: ["sessionId": "s1", "configOptions": [
            ["id": "model", "category": "model", "currentValue": "a", "options": [["value": "a"], ["value": "b"]]]]])
        transport.on("session/set_config_option", result: ["configOptions": [["id": "model", "category": "model", "currentValue": "b"]]])
        transport.on("session/delete", result: [:])
        transport.on("session/prompt") { _, _ in
            for text in reply {
                transport.notify("session/update", ["sessionId": "s1", "update": [
                    "sessionUpdate": "agent_message_chunk", "content": ["type": "text", "text": .string(text)]]])
            }
            return ["stopReason": "end_turn"]
        }
        return transport
    }

    private func agent(_ cli: AgentCLI, _ transport: FakeLineTransport, _ launches: Launches = Launches()) -> ACPAgentConnector {
        ACPAgentConnector(cli, locator: locator, runner: RecordingCommandRunner(),
                          launch: { launches.add($1, $2, $3); return transport }, openTerminal: { _ in })
    }

    private func request(_ agent: any AgentRuntimePort, model: String) -> TextGenerationRequest {
        TextGenerationRequest(prompt: "Sugira um título", selection: AgentSelection(providerID: agent.providerID, modelID: model), workingDirectory: "/projeto")
    }

    @Test func onlyAgentsThatCanTurnToolsOffGenerateText() async {
        #expect(GitHubCopilotConnector(openTerminal: { _ in }).runtimeCapabilities.textGeneration)
        #expect(agent(.openCode, server()).runtimeCapabilities.textGeneration)
        let antigravity = agent(.antigravity, server())
        #expect(!antigravity.runtimeCapabilities.textGeneration)
        await #expect(throws: NormalizedError.self) { try await antigravity.generateText(request(antigravity, model: "")) }
    }

    /// Pasta vazia: nem as instruções nem os arquivos do projeto entram no pedido.
    @Test func openCodeRunsWithoutToolsAndDeletesTheSession() async throws {
        let transport = server(delete: true), launches = Launches()
        let agent = agent(.openCode, transport, launches)
        #expect(try await agent.generateText(request(agent, model: "opencode/b")) == "título curto")
        let launch = try #require(launches.last)
        #expect(launch.isEmptyFolder && launch.directory != "/projeto")
        #expect(!FileManager.default.fileExists(atPath: launch.directory))
        let config = try JSONValue.parse(Data(try #require(launch.environment["OPENCODE_CONFIG_CONTENT"]).utf8))
        let name = try #require(config["default_agent"]?.string)
        let deny: JSONValue = [["action": "*", "resource": "*", "effect": "deny"]]
        #expect(config["permissions"] == deny)
        #expect(config["agents"]?[name]?["permissions"] == deny)
        #expect(config["agents"]?["title"]?["disabled"]?.bool == true)
        #expect(transport.sent("session/set_config_option").first?["params"]?["value"]?.string == "b")
        #expect(transport.sent("session/delete").first?["params"] == ["sessionId": "s1"])
    }

    @Test func copilotRunsWithoutTools() async throws {
        let transport = server(), launches = Launches()
        let copilot = GitHubCopilotConnector(locator: locator, transportFactory: { launches.add($1, $2, [:]); return transport }, openTerminal: { _ in })
        #expect(try await copilot.generateText(request(copilot, model: "github-copilot/b")) == "título curto")
        #expect(launches.last?.arguments.contains("--available-tools=") == true)
        #expect(launches.last?.arguments.contains("--no-custom-instructions") == true)
        #expect(transport.sent("session/delete").isEmpty)
    }

    @Test func emptyReplyIsAnError() async throws {
        let agent = agent(.openCode, server(reply: []))
        await #expect(throws: NormalizedError.self) { try await agent.generateText(request(agent, model: "")) }
    }

    @Test func skillsAreCitedWithASlash() {
        for caps in [GitHubCopilotConnector(openTerminal: { _ in }).runtimeCapabilities, agent(.antigravity, server()).runtimeCapabilities,
                     agent(.openCode, server()).runtimeCapabilities] { #expect(caps.skillMention == .slash) }
    }
}
