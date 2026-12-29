import Foundation
import Testing
import Domain
import Application
@testable import Adapters

/// Cada conta roda a CLI na própria pasta, em todo processo que abre. Tudo aqui é sintético.
@Suite("Contas separadas por pasta")
struct AccountProfilesTests {
    private static let folder = "/contas/b"

    /// Grava comandos e processos com o ambiente acrescentado a cada um.
    private final class Recorder: CommandRunning, @unchecked Sendable {
        private let lock = NSLock()
        private var _commands: [(args: [String], environment: [String: String])] = []
        private var _launches: [(args: [String], environment: [String: String])] = []
        var output: [String: String] = [:]
        var transport: @Sendable () -> any LineTransport = { FakeLineTransport() }
        var commands: [(args: [String], environment: [String: String])] { lock.withLock { _commands } }
        var launches: [(args: [String], environment: [String: String])] { lock.withLock { _launches } }

        func run(_ executable: String, _ arguments: [String], workingDirectory: String?, timeout: Double) async throws -> CommandResult {
            try await run(executable, arguments, workingDirectory: workingDirectory, timeout: timeout, environment: [:])
        }
        func run(_ executable: String, _ arguments: [String], workingDirectory: String?, timeout: Double,
                 environment: [String: String]) async throws -> CommandResult {
            lock.withLock { _commands.append((arguments, environment)) }
            let known = output[arguments.joined(separator: " ")]
            return CommandResult(exitCode: known == nil ? 1 : 0, stdout: known ?? "", stderr: "")
        }
        func launch(_ arguments: [String], _ environment: [String: String]) -> any LineTransport {
            lock.withLock { _launches.append((arguments, environment)) }
            return transport()
        }
    }

    private final class Box<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var _value: T
        init(_ value: T) { _value = value }
        var value: T { get { lock.withLock { _value } } set { lock.withLock { _value = newValue } } }
    }

    private func locator(_ name: String) -> ExecutableLocator {
        ExecutableLocator(isExecutable: { $0 == "/opt/homebrew/bin/\(name)" }, loginShellPath: { nil }, processPath: "", home: "/x")
    }

    private static func acpServer() -> FakeLineTransport {
        let transport = FakeLineTransport()
        transport.on("initialize", result: ["protocolVersion": 1, "agentInfo": ["version": "1.0.129"]])
        transport.on("session/new", result: ["sessionId": "s", "configOptions": [
            ["id": "model", "category": "model", "currentValue": "auto", "options": [["value": "auto", "name": "Auto"]]]]])
        return transport
    }

    // MARK: Claude

    @Test("Claude: toda execução da conta usa a pasta dela, e a principal roda sem a variável")
    func claude() async throws {
        let recorder = Recorder(), opened = Box<[String]>([])
        recorder.output = ["--version": "2.1.358 (Claude Code)",
                           "auth status --json": #"{"loggedIn":true,"authMethod":"claude.ai","apiProvider":"firstParty","email":"pessoa@exemplo.test","orgName":"Exemplo","subscriptionType":"max"}"#]
        let main = ClaudeCodeConnector(locator: locator("claude"), runner: recorder,
                                       launch: { recorder.launch($1, $3) }, openTerminal: { opened.value = $0 })
        let account = try #require(main.makeAccount(folder: Self.folder) as? ClaudeCodeConnector)
        let expected = ["CLAUDE_CONFIG_DIR": Self.folder]
        let state = await account.currentState()
        #expect(state.details?.identity == "pessoa@exemplo.test · Exemplo")
        #expect(state.details?.account == "pessoa@exemplo.test (Claude Max)")
        #expect(recorder.commands.allSatisfy { $0.environment == expected })
        recorder.transport = { let t = FakeLineTransport(); t.close(); return t }
        _ = try? await account.availableModels()
        _ = await account.usageLimits()
        _ = try? await account.generateText(TextGenerationRequest(prompt: "x", selection: AgentSelection(providerID: account.providerID, modelID: "m"), workingDirectory: nil))
        for try await _ in account.startTurn(turn(account.providerID)) {}
        #expect(recorder.launches.count == 4)
        #expect(recorder.launches.allSatisfy { $0.environment == expected })

        let before = recorder.commands.count
        #expect(await main.currentState().isEstablished)
        #expect(recorder.commands.dropFirst(before).allSatisfy { $0.environment.isEmpty })

        recorder.output["auth status --json"] = #"{"loggedIn":false}"#
        #expect(await account.connect() == .loginRequired)
        #expect(opened.value == ["/usr/bin/env", "CLAUDE_CONFIG_DIR=\(Self.folder)", "/opt/homebrew/bin/claude", "auth", "login"])
        #expect(await main.connect() == .loginRequired)
        #expect(opened.value == ["/opt/homebrew/bin/claude", "auth", "login"])
        #expect(main.runtimeCapabilities.multipleAccounts)
        #expect(main.defaultAccountFolder?.hasSuffix("/.claude") == true)
    }

    private func turn(_ provider: ConnectorID) -> AgentTurnRequest {
        AgentTurnRequest(sessionID: SessionID(), providerSessionRef: nil, text: "oi", selection: AgentSelection(providerID: provider, modelID: "m"),
                         context: [], workingDirectory: "/tmp")
    }

    // MARK: Codex

    @Test("Codex: um app-server por conta, com a identidade sem o plano")
    func codex() async throws {
        let recorder = Recorder()
        recorder.output = ["--version": "codex-cli 0.179.0"]
        recorder.transport = {
            let t = FakeLineTransport()
            t.on("initialize", result: [:])
            t.on("account/read", result: ["account": ["type": "chatgpt", "email": "pessoa@exemplo.test", "planType": "plus"]])
            return t
        }
        let main = CodexConnector(locator: locator("codex"), runner: recorder, launch: { recorder.launch($1, $2) }, openURL: { _ in })
        let account = try #require(main.makeAccount(folder: Self.folder) as? CodexConnector)
        #expect(await account.currentState().details?.identity == "pessoa@exemplo.test")
        #expect(await main.currentState().isEstablished)
        #expect(recorder.launches.map(\.environment) == [["CODEX_HOME": Self.folder], [:]])
        // Desconectar uma conta não encerra a outra.
        _ = await account.disconnect()
        #expect(await main.currentState().isEstablished)
        #expect(recorder.launches.count == 2)
        #expect(main.runtimeCapabilities.multipleAccounts)
    }

    @Test("Codex: a pasta nova pede o Keychain, e uma existente não é alterada")
    func codexFolder() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mw-codex-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("config.toml")
        let main = CodexConnector(openURL: { _ in })
        try main.prepareAccountFolder(folder.path)
        #expect(try String(contentsOf: file, encoding: .utf8) == "cli_auth_credentials_store = \"keyring\"\n")
        try "model = \"x\"\n".write(to: file, atomically: true, encoding: .utf8)
        try main.prepareAccountFolder(folder.path)
        #expect(try String(contentsOf: file, encoding: .utf8) == "model = \"x\"\n")
    }

    // MARK: Copilot

    @Test("Copilot: sem login próprio, a conta não usa o login do gh nem abre um turno")
    func copilotRefusesTheSharedLogin() async throws {
        let recorder = Recorder(), status = Box<JSONValue>(["isAuthenticated": true, "authType": "gh-cli", "login": "outra-pessoa"])
        let readFolders = Box<[String?]>([]), opened = Box<[String]>([])
        recorder.transport = { Self.acpServer() }
        let main = GitHubCopilotConnector(locator: locator("copilot"), launch: { recorder.launch($1, $3) },
                                          quotaReader: { _, _ in throw JSONRPCError.closed },
                                          accountReader: { readFolders.value.append($1["COPILOT_HOME"]); return status.value },
                                          openTerminal: { opened.value = $0 })
        let account = try #require(main.makeAccount(folder: Self.folder) as? GitHubCopilotConnector)
        #expect(await account.connect() == .loginRequired)
        #expect(opened.value.contains("COPILOT_HOME=\(Self.folder)"))
        #expect(opened.value.suffix(2) == ["/opt/homebrew/bin/copilot", "login"])
        var failure: NormalizedError?
        for try await event in account.startTurn(turn(account.providerID)) { if case .failed(let error) = event { failure = error } }
        #expect(failure?.code == "copilot-login")
        await #expect(throws: (any Error).self) { try await account.availableModels() }
        #expect(recorder.launches.isEmpty)
        #expect(readFolders.value.allSatisfy { $0 == Self.folder })

        status.value = ["isAuthenticated": true, "authType": "user", "login": "pessoa-exemplo"]
        #expect(await account.currentState().details?.identity == "pessoa-exemplo")
        #expect(recorder.launches.last?.environment == ["COPILOT_HOME": Self.folder])
        // O perfil padrão continua aceitando o login do gh.
        status.value = ["isAuthenticated": true, "authType": "gh-cli", "login": "outra-pessoa"]
        #expect(await main.currentState().details?.identity == "outra-pessoa")
        #expect(recorder.launches.last?.environment == [:])
    }

    // MARK: OpenCode

    @Test("OpenCode: login, uso e turnos ficam nas pastas do perfil, sem o serviço compartilhado")
    func openCode() async throws {
        let recorder = Recorder(), opened = Box<[String]>([])
        recorder.output = ["--version": "2.6.6", "auth list --format json --standalone": "[]"]
        recorder.transport = { Self.acpServer() }
        let main = ACPAgentConnector(.openCode, locator: locator("opencode"), runner: recorder,
                                     launch: { recorder.launch($1, $3) }, openTerminal: { opened.value = $0 })
        let account = try #require(main.makeAccount(folder: Self.folder) as? ACPAgentConnector)
        let expected = ["XDG_DATA_HOME": Self.folder + "/data", "XDG_STATE_HOME": Self.folder + "/state"]
        #expect(await account.connect() == .loginRequired)
        #expect(opened.value == ["/usr/bin/env", "XDG_DATA_HOME=\(Self.folder)/data", "XDG_STATE_HOME=\(Self.folder)/state",
                                 "/opt/homebrew/bin/opencode", "auth", "login", "--standalone"])
        recorder.output["auth list --format json --standalone"] = #"[{"id":"exemplo"}]"#
        let state = await account.currentState()
        #expect(state.isEstablished)
        #expect(state.details?.identity == nil)
        _ = await account.accountTokens()
        _ = try await account.availableModels()
        #expect(recorder.commands.allSatisfy { $0.environment == expected })
        #expect(recorder.commands.contains { $0.args.starts(with: ["stats", "--json"]) && $0.args.last == "--standalone" })
        #expect(recorder.launches.last?.environment.filter { expected.keys.contains($0.key) } == expected)
        #expect(main.accountNotice != nil)
        #expect(main.runtimeCapabilities.multipleAccounts)
    }

    @Test("Antigravity continua com uma conta")
    func antigravity() {
        #expect(!ACPAgentConnector(.antigravity, openTerminal: { _ in }).runtimeCapabilities.multipleAccounts)
    }

    // MARK: Ambiente

    @Test("o ambiente da conta troca a pasta herdada, descarta credenciais e não herda desvios de armazenamento")
    func environment() {
        let base = ["CLAUDE_CONFIG_DIR": "/outra", "CLAUDE_SECURESTORAGE_CONFIG_DIR": "/outra", "CODEX_SQLITE_HOME": "/outra",
                    "EXEMPLO_API_KEY": "x", "PATH": "/bin"]
        let merged = AgentProfile.apply(["CLAUDE_CONFIG_DIR": Self.folder], to: EnvironmentSanitizer.sanitize(base))
        #expect(merged == ["CLAUDE_CONFIG_DIR": Self.folder, "PATH": "/bin"])
        #expect(AgentProfile.apply([:], to: base) == base)
    }
}
