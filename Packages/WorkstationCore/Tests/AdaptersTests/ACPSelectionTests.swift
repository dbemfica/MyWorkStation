import Foundation
import Testing
import Domain
import Application
@testable import Adapters

@Suite("Modelo, esforço e permissão via ACP")
struct ACPSelectionTests {
    /// CLI simulada: guarda a escolha atual e devolve as opções, que mudam conforme o modelo.
    private final class FakeCLI: @unchecked Sendable {
        let transport = FakeLineTransport()
        private let lock = NSLock()
        private var model = "a"
        private var effort = "low"
        private var permission: String
        private let permissionOption: (id: String, category: String, values: [String])?

        init(permission: String = "off", option: (id: String, category: String, values: [String])? = nil) {
            self.permission = permission
            permissionOption = option
            transport.on("initialize", result: ["protocolVersion": 1, "agentInfo": ["version": "9.9.9"],
                                                "agentCapabilities": ["loadSession": true]])
            transport.on("session/new") { [unowned self] _, _ in options(extra: ["sessionId": "s1"]) }
            transport.on("session/load") { [unowned self] _, _ in options() }
            transport.on("session/prompt", result: ["stopReason": "end_turn"])
            transport.on("session/set_config_option") { [unowned self] _, params in
                let value = params["value"]?.string ?? ""
                lock.withLock {
                    switch params["configId"]?.string {
                    case "model": (model, effort) = (value, "medium")
                    case "effort": effort = value
                    default: self.permission = value
                    }
                }
                return options()
            }
        }

        private func options(extra: [String: JSONValue] = [:]) -> JSONValue {
            lock.withLock {
                var list: [JSONValue] = [[
                    "id": "model", "category": "model", "currentValue": .string(model),
                    "options": [["value": "a", "name": "Casa / Modelo A"], ["value": "a", "name": "Casa / Modelo A"],
                                ["value": "b", "name": "Modelo B", "description": "Rápido"], ["value": "c", "name": "Modelo C"]],
                ]]
                let efforts = ["a": ["low", "high"], "b": ["medium", "max"]][model] ?? []
                if !efforts.isEmpty {
                    list.append(["id": "effort", "category": "thought_level", "currentValue": .string(effort),
                                 "options": .array(efforts.map { ["value": .string($0), "name": .string($0)] })])
                }
                if let permissionOption {
                    list.append(["id": .string(permissionOption.id), "category": .string(permissionOption.category),
                                 "currentValue": .string(permission),
                                 "options": .array(permissionOption.values.map { ["value": .string($0), "name": .string($0)] })])
                }
                return .object(extra.merging(["configOptions": .array(list)]) { $1 })
            }
        }

        /// Opções trocadas, na ordem do envio (`modelo=b`).
        var changes: [String] {
            transport.sent("session/set_config_option").map {
                "\($0["params"]?["configId"]?.string ?? "")=\($0["params"]?["value"]?.string ?? "")"
            }
        }
    }

    private final class Launches: @unchecked Sendable {
        private let lock = NSLock()
        private var _arguments: [[String]] = []
        var arguments: [[String]] { lock.withLock { _arguments } }
        func add(_ arguments: [String]) { lock.withLock { _arguments.append(arguments) } }
    }

    private static let copilotPermissions = (id: "allow_all", category: "permissions", values: ["off", "auto", "on"])
    private static let googleModes = (id: "mode", category: "mode", values: ["default", "accept-edits", "auto", "plan"])

    private func locator(_ name: String) -> ExecutableLocator {
        ExecutableLocator(isExecutable: { $0 == "/mock/" + name }, loginShellPath: { nil }, processPath: "/mock", home: "/mock")
    }

    private func copilot(_ cli: FakeCLI, _ launches: Launches = Launches()) -> GitHubCopilotConnector {
        GitHubCopilotConnector(locator: locator("copilot"),
                               transportFactory: { _, arguments, _ in launches.add(arguments); return cli.transport }, openTerminal: { _ in })
    }

    private func agent(_ provider: AgentCLI, _ cli: FakeCLI, _ launches: Launches = Launches()) -> ACPAgentConnector {
        ACPAgentConnector(provider, locator: locator(provider.executable), runner: RecordingCommandRunner(),
                          transportFactory: { _, arguments, _ in launches.add(arguments); return cli.transport }, openTerminal: { _ in })
    }

    private func run(_ runtime: any AgentRuntimePort, model: String = "default", effort: String? = nil,
                     mode: PermissionMode = .supervised, ref: String? = nil) async throws -> [AgentEvent] {
        let request = AgentTurnRequest(
            sessionID: SessionID(), providerSessionRef: ref, text: "Oi",
            selection: AgentSelection(providerID: runtime.providerID, modelID: "\(runtime.providerID.rawValue)/\(model)", effort: effort),
            context: [], workingDirectory: "/synthetic", permissionMode: mode)
        var events: [AgentEvent] = []
        for try await event in runtime.startTurn(request) { events.append(event) }
        return events
    }

    // MARK: Catálogo

    @Test(arguments: ["github-copilot", "antigravity", "opencode"])
    func listsEachModelWithItsOwnEfforts(_ id: String) async throws {
        let cli = FakeCLI(), launches = Launches()
        let runtime: any AgentRuntimePort = switch id {
        case "github-copilot": copilot(cli, launches)
        case "antigravity": agent(.antigravity, cli, launches)
        default: agent(.openCode, cli, launches)
        }
        let models = try await runtime.availableModels()
        #expect(models.map(\.id) == ["\(id)/a", "\(id)/b", "\(id)/c"])
        #expect(models.map(\.efforts) == [["low", "high"], ["medium", "max"], []])
        // O modelo atual mantém o esforço que o usuário configurou na CLI.
        #expect(models.map(\.defaultEffort) == ["low", "medium", nil])
        #expect(models.map(\.isDefault) == [true, false, false])
        #expect(models.map(\.displayName) == ["Modelo A", "Modelo B", "Modelo C"])
        #expect(models.first?.vendor == "Casa")
        #expect(models.map(\.detail) == ["Casa", "Rápido", nil])
        // A lista fica guardada: abrir o seletor não abre a CLI de novo, e nada vai ao modelo.
        _ = try await runtime.availableModels()
        #expect(launches.arguments.count == 1)
        #expect(cli.transport.sent("session/prompt").isEmpty)
    }

    // MARK: Turno

    @Test func appliesModelThenEffortThenPermission() async throws {
        let cli = FakeCLI(option: Self.copilotPermissions)
        let events = try await run(copilot(cli), model: "b", effort: "max", mode: .auto)
        #expect(cli.changes == ["model=b", "effort=max", "allow_all=auto"])
        #expect(events.last == .completed)
    }

    @Test func sendsOnlyWhatDiffersFromTheSession() async throws {
        let cli = FakeCLI(option: Self.copilotPermissions)
        _ = try await run(copilot(cli), model: "a", effort: "low")
        #expect(cli.changes.isEmpty)
    }

    @Test func effortTheModelDoesNotOfferIsNotSent() async throws {
        let cli = FakeCLI()
        _ = try await run(agent(.openCode, cli), model: "c", effort: "high")
        #expect(cli.changes == ["model=c"])
    }

    @Test(arguments: [(PermissionMode.supervised, "default"), (.acceptEdits, "accept-edits"), (.auto, "auto"), (.fullAccess, "default")])
    func antigravityUsesItsNativeModes(_ mode: PermissionMode, _ expected: String) async throws {
        let cli = FakeCLI(permission: "plan", option: Self.googleModes), launches = Launches()
        let google = agent(.antigravity, cli, launches)
        _ = try await run(google, mode: mode)
        #expect(cli.changes == ["mode=\(expected)"])
        #expect(launches.arguments == [mode == .fullAccess ? ["acp", "--dangerously-skip-permissions"] : ["acp"]])
    }

    /// Uma sessão que ficou em acesso total volta a pedir aprovação quando o app diz Supervisionado.
    @Test func resumedSessionGoesBackToSupervised() async throws {
        let cli = FakeCLI(permission: "on", option: Self.copilotPermissions)
        _ = try await run(copilot(cli), ref: "salva")
        #expect(cli.changes == ["allow_all=off"])
    }

    /// A organização pode bloquear um modo: o turno falha com explicação em vez de rodar em outro.
    @Test func blockedPermissionFailsBeforeThePrompt() async throws {
        let cli = FakeCLI(option: (id: "allow_all", category: "permissions", values: ["off"]))
        let events = try await run(copilot(cli), mode: .fullAccess)
        guard case .failed(let error) = events.last else { Issue.record("O turno deveria falhar"); return }
        #expect(error.code == "copilot-permission")
        #expect(cli.transport.sent("session/prompt").isEmpty)
    }

    @Test func eachAgentDeclaresOnlyTheModesItHas() {
        #expect(copilot(FakeCLI()).runtimeCapabilities.permissionModes == [.auto, .fullAccess])
        #expect(agent(.antigravity, FakeCLI()).runtimeCapabilities.permissionModes == [.acceptEdits, .auto, .fullAccess])
        #expect(agent(.openCode, FakeCLI()).runtimeCapabilities.permissionModes == [.acceptEdits, .fullAccess])
    }

    @Test(arguments: [AgentCLI.antigravity, .openCode])
    func providerFailureEndsTheTurnWithError(_ provider: AgentCLI) async throws {
        let cli = FakeCLI()
        cli.transport.on("session/prompt") { _, _ in
            let id = cli.transport.sent("session/prompt").last?["id"] ?? .null
            cli.transport.emit(["jsonrpc": "2.0", "id": id, "error": ["code": -32603, "message": "Falha sintética"]])
            return nil
        }
        let events = try await run(agent(provider, cli))
        guard case .failed(let error) = events.last else { Issue.record("O turno deveria falhar"); return }
        #expect(error.message == "Falha sintética")
        #expect(!events.contains(.completed))
    }
}
