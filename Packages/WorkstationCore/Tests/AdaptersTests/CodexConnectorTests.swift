import Foundation
import Testing
import Domain
import Application
@testable import Adapters

@Suite("Conector Codex (app-server simulado)")
struct CodexConnectorTests {
    final class Harness: @unchecked Sendable {
        let transport = FakeLineTransport()
        let urls = URLRecorder()
        let connector: CodexConnector

        init(account: String = "account-chatgpt", found: Bool = true, version: String = "codex-cli 0.179.0") {
            let transport = self.transport
            let urls = self.urls
            transport.on("initialize", result: ["userAgent": "codex/0.179", "codexHome": "/tmp/codex", "platformFamily": "unix", "platformOs": "macos"])
            transport.on("account/read", result: Fixture.json(account))
            transport.on("model/list") { _, params in
                params["cursor"]?.string == "c2" ? Fixture.json("model-list-page2") : Fixture.json("model-list-page1")
            }
            connector = CodexConnector(
                locator: ExecutableLocator(isExecutable: { found && $0 == "/opt/homebrew/bin/codex" }, loginShellPath: { nil }, processPath: "", home: "/x"),
                runner: FakeCommandRunner(results: ["codex --version": CommandResult(exitCode: 0, stdout: version + "\n", stderr: "")]),
                transportFactory: { path, args in
                    #expect(path == "/opt/homebrew/bin/codex")
                    #expect(args == ["app-server"])
                    return transport
                },
                openURL: { urls.open($0) })
        }
    }

    @Test func missingToolIsReported() async {
        let h = Harness(found: false)
        #expect(await h.connector.checkPrerequisites() == .toolMissing(tool: "codex"))
    }

    @Test func oldVersionIsIncompatible() async {
        let h = Harness(version: "codex-cli 0.10.0")
        guard case .incompatibleVersion(let found, _) = await h.connector.checkPrerequisites() else { Issue.record("esperava versão incompatível"); return }
        #expect(found == "0.10.0")
    }

    @Test func initializesThenReadsChatGPTAccount() async throws {
        let h = Harness()
        let state = await h.connector.currentState()
        guard case .ready(let details) = state else { Issue.record("esperava pronto: \(state)"); return }
        #expect(details.account == "pessoa@exemplo.test (ChatGPT plus)")
        #expect(details.toolVersion == "0.179.0")
        let initialize = try #require(h.transport.sent("initialize").first)
        #expect(initialize["params"]?["clientInfo"]?["name"]?.string == "my_workstation")
        #expect(h.transport.sent("initialized").count == 1)
    }

    @Test func noAccountRequiresLogin() async {
        let h = Harness(account: "account-none")
        #expect(await h.connector.currentState() == .loginRequired)
    }

    @Test func apiKeyAccountIsRejected() async {
        let h = Harness(account: "account-apikey")
        guard case .unavailable(let reason) = await h.connector.currentState() else { Issue.record("esperava indisponível"); return }
        #expect(reason.contains("chave"))
    }

    @Test func connectStartsChatGPTLoginAndOpensOfficialURL() async throws {
        let h = Harness(account: "account-none")
        h.transport.on("account/login/start", result: ["type": "chatgpt", "loginId": "L1", "authUrl": "https://auth.openai.com/authorize?x=1"])
        let task = Task { await h.connector.connect() }
        await h.transport.waitFor("account/login/start")
        let params = try #require(h.transport.sent("account/login/start").first?["params"])
        #expect(params["type"]?.string == "chatgpt")
        #expect(params["apiKey"] == nil)
        for _ in 0..<100 where h.urls.urls.isEmpty { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(h.urls.urls.first?.host() == "auth.openai.com")
        h.transport.on("account/read", result: Fixture.json("account-chatgpt"))
        h.transport.notify("account/login/completed", ["loginId": "L1", "success": true, "error": nil, "onboardingEntrypoint": nil])
        let state = await task.value
        #expect(state.isEstablished)
    }

    @Test func failedLoginIsNormalized() async {
        let h = Harness(account: "account-none")
        h.transport.on("account/login/start", result: ["type": "chatgpt", "loginId": "L1", "authUrl": "https://auth.openai.com/a"])
        let task = Task { await h.connector.connect() }
        await h.transport.waitFor("account/login/start")
        try? await Task.sleep(for: .milliseconds(20))
        h.transport.notify("account/login/completed", ["loginId": "L1", "success": false, "error": "cancelado", "onboardingEntrypoint": nil])
        guard case .error(let error) = await task.value else { Issue.record("esperava erro"); return }
        #expect(error.code == "login-failed")
    }

    @Test func listsVisibleModelsAcrossPagesWithCapabilities() async throws {
        let h = Harness()
        let models = try await h.connector.availableModels()
        #expect(models.map(\.id) == ["gpt-5.5", "gpt-5.5-mini"])
        #expect(models[0].efforts == ["low", "medium", "high"])
        #expect(models[0].defaultEffort == "medium")
        #expect(models[0].speeds == ["default", "fast"])
        #expect(models[0].isDefault)
        #expect(models[1].efforts.isEmpty)
        #expect(models.allSatisfy { $0.providerID == ConnectorID("codex") })
    }

    func request(ref: String? = nil, text: String = "Revise o login", context: [ContextItem] = []) -> AgentTurnRequest {
        AgentTurnRequest(sessionID: SessionID(), providerSessionRef: ref, text: text,
                         selection: AgentSelection(providerID: ConnectorID("codex"), modelID: "gpt-5.5", effort: "high", speed: "fast"),
                         context: context, workingDirectory: "/tmp/projeto")
    }

    @Test func turnStartsThreadAndStreamsNormalizedEvents() async throws {
        let h = Harness()
        h.transport.on("thread/start", result: ["thread": ["id": "T1"], "model": "gpt-5.5"])
        h.transport.on("turn/start", result: ["turn": ["id": "U1", "status": "inProgress", "items": []]])
        let stream = h.connector.startTurn(request())
        var events: [AgentEvent] = []
        let collector = Task { for try await e in stream { events.append(e) }; return events }
        await h.transport.waitFor("turn/start")
        h.transport.notify("turn/started", ["threadId": "T1", "turn": ["id": "U1", "status": "inProgress", "items": []]])
        h.transport.notify("item/agentMessage/delta", ["threadId": "T1", "turnId": "U1", "itemId": "I1", "delta": "Olá "])
        h.transport.notify("item/agentMessage/delta", ["threadId": "OUTRA", "turnId": "X", "itemId": "I9", "delta": "não é meu"])
        h.transport.notify("item/agentMessage/delta", ["threadId": "T1", "turnId": "U1", "itemId": "I1", "delta": "mundo"])
        h.transport.notify("item/completed", ["threadId": "T1", "turnId": "U1", "item": ["type": "agentMessage", "id": "I1", "text": "Olá mundo"]])
        h.transport.notify("turn/completed", ["threadId": "T1", "turn": ["id": "U1", "status": "completed", "items": []]])
        let result = try await collector.value
        #expect(result == [.accepted(runID: RunID("U1"), providerSessionRef: "T1"), .textDelta("Olá "), .textDelta("mundo"),
                           .messageCompleted("Olá mundo"), .completed])

        let threadParams = try #require(h.transport.sent("thread/start").first?["params"])
        #expect(threadParams["cwd"]?.string == "/tmp/projeto")
        #expect(threadParams["model"]?.string == "gpt-5.5")
        #expect(threadParams["approvalPolicy"]?.string == "on-request")
        let turnParams = try #require(h.transport.sent("turn/start").first?["params"])
        #expect(turnParams["threadId"]?.string == "T1")
        #expect(turnParams["effort"]?.string == "high")
        #expect(turnParams["serviceTier"]?.string == "fast")
        #expect(turnParams["input"]?.array?.first?["text"]?.string == "Revise o login")
    }

    @Test func contextIsSentAsDocumentedTextAndMentions() async throws {
        let h = Harness()
        h.transport.on("thread/start", result: ["thread": ["id": "T1"]])
        h.transport.on("turn/start", result: ["turn": ["id": "U1", "status": "inProgress", "items": []]])
        let file = ContextItem(kind: .file, source: nil, title: "main.swift", externalID: "/tmp/projeto/main.swift", scope: nil)
        let issue = ContextItem(kind: .issue, source: ConnectorID("github"), title: "GitHub Issue · #12", externalID: "o/r#12", scope: "o/r")
        let stream = h.connector.startTurn(request(context: [file, issue]))
        let collector = Task { for try await _ in stream {} }
        await h.transport.waitFor("turn/start")
        let input = try #require(h.transport.sent("turn/start").first?["params"]?["input"]?.array)
        #expect(input.contains { $0["type"]?.string == "mention" && $0["path"]?.string == "/tmp/projeto/main.swift" })
        #expect(input.first?["text"]?.string?.contains("GitHub Issue · #12") == true)
        h.transport.notify("turn/completed", ["threadId": "T1", "turn": ["id": "U1", "status": "completed", "items": []]])
        try await collector.value
    }

    @Test func nonUUIDProviderRefStartsNewThreadInsteadOfResuming() async throws {
        // Referência de outro runtime (ex.: sessão simulada) não pode ser retomada como thread do Codex.
        let h = Harness()
        h.transport.on("thread/start", result: ["thread": ["id": "11111111-2222-3333-4444-555555555555"]])
        h.transport.on("turn/start", result: ["turn": ["id": "U3", "status": "inProgress", "items": []]])
        let stream = h.connector.startTurn(request(ref: "sim-7f3c"))
        let collector = Task { for try await _ in stream {} }
        await h.transport.waitFor("turn/start")
        #expect(h.transport.sent("thread/resume").isEmpty)
        #expect(h.transport.sent("thread/start").count == 1)
        h.transport.notify("turn/completed", ["threadId": "11111111-2222-3333-4444-555555555555", "turn": ["id": "U3", "status": "completed", "items": []]])
        try await collector.value
    }

    @Test func existingThreadIsResumedInNewProcess() async throws {
        let h = Harness()
        h.transport.on("thread/resume", result: ["thread": ["id": "01a290ff-aba0-7c93-8f7b-99c89d8b2e6d"]])
        h.transport.on("turn/start", result: ["turn": ["id": "U2", "status": "inProgress", "items": []]])
        let stream = h.connector.startTurn(request(ref: "01a290ff-aba0-7c93-8f7b-99c89d8b2e6d"))
        let collector = Task { for try await _ in stream {} }
        await h.transport.waitFor("turn/start")
        #expect(h.transport.sent("thread/resume").first?["params"]?["threadId"]?.string == "01a290ff-aba0-7c93-8f7b-99c89d8b2e6d")
        #expect(h.transport.sent("thread/start").isEmpty)
        h.transport.notify("turn/completed", ["threadId": "01a290ff-aba0-7c93-8f7b-99c89d8b2e6d", "turn": ["id": "U2", "status": "completed", "items": []]])
        try await collector.value
    }

    @Test func approvalRequestRoundTrip() async throws {
        let h = Harness()
        h.transport.on("thread/start", result: ["thread": ["id": "T1"]])
        h.transport.on("turn/start", result: ["turn": ["id": "U1", "status": "inProgress", "items": []]])
        let stream = h.connector.startTurn(request())
        var iterator = stream.makeAsyncIterator()
        await h.transport.waitFor("turn/start")
        h.transport.notify("turn/started", ["threadId": "T1", "turn": ["id": "U1", "status": "inProgress", "items": []]])
        _ = try await iterator.next()
        h.transport.serverRequest(id: 41, "item/commandExecution/requestApproval",
                                  ["threadId": "T1", "turnId": "U1", "itemId": "C1", "command": "swift test", "cwd": "/tmp/projeto",
                                   "reason": "Rodar testes", "kind": "command", "startedAtMs": 0, "environmentId": nil])
        guard case .approvalRequested(let approval)? = try await iterator.next() else { Issue.record("esperava aprovação"); return }
        #expect(approval.summary.contains("swift test"))
        await h.connector.respond(to: approval, decision: .approveForSession)
        let response = try #require(h.transport.sent.last)
        #expect(response["id"] == 41)
        #expect(response["result"]?["decision"]?.string == "acceptForSession")
    }

    @Test func interruptAndFailureAreNormalized() async throws {
        let h = Harness()
        h.transport.on("thread/start", result: ["thread": ["id": "T1"]])
        h.transport.on("turn/start", result: ["turn": ["id": "U1", "status": "inProgress", "items": []]])
        h.transport.on("turn/interrupt", result: [:])
        let stream = h.connector.startTurn(request())
        let collector = Task { var e: [AgentEvent] = []; for try await x in stream { e.append(x) }; return e }
        await h.transport.waitFor("turn/start")
        await h.connector.cancelTurn(runID: RunID("U1"))
        #expect(h.transport.sent("turn/interrupt").first?["params"] == ["threadId": "T1", "turnId": "U1"])
        h.transport.notify("turn/completed", ["threadId": "T1", "turn": ["id": "U1", "status": "interrupted", "items": []]])
        #expect(try await collector.value.last == .cancelled)

        h.transport.on("turn/start", result: ["turn": ["id": "U3", "status": "inProgress", "items": []]])
        let stream2 = h.connector.startTurn(request(ref: "T1"))
        let collector2 = Task { var e: [AgentEvent] = []; for try await x in stream2 { e.append(x) }; return e }
        await h.transport.waitFor("turn/start", count: 2)
        h.transport.notify("turn/completed", ["threadId": "T1", "turn": ["id": "U3", "status": "failed", "items": [],
                                                                          "error": ["message": "Limite de uso atingido", "codexErrorInfo": nil, "additionalDetails": nil]]])
        guard case .failed(let error)? = try await collector2.value.last else { Issue.record("esperava falha"); return }
        #expect(error.message == "Limite de uso atingido")
    }

    @Test func subagentActivityIsReported() async throws {
        let h = Harness()
        h.transport.on("thread/start", result: ["thread": ["id": "T1"]])
        h.transport.on("turn/start", result: ["turn": ["id": "U1", "status": "inProgress", "items": []]])
        let stream = h.connector.startTurn(request())
        let collector = Task { var e: [AgentEvent] = []; for try await x in stream { e.append(x) }; return e }
        await h.transport.waitFor("turn/start")
        h.transport.notify("item/started", ["threadId": "T1", "turnId": "U1", "startedAtMs": 0,
                                            "item": ["type": "collabAgentToolCall", "id": "S1", "tool": "spawnAgent", "status": "inProgress",
                                                     "senderThreadId": "T1", "receiverThreadIds": ["T2"], "prompt": "Ler testes", "agentsStates": [:]]])
        h.transport.notify("item/completed", ["threadId": "T1", "turnId": "U1", "completedAtMs": 0,
                                              "item": ["type": "collabAgentToolCall", "id": "S1", "tool": "spawnAgent", "status": "completed",
                                                       "senderThreadId": "T1", "receiverThreadIds": ["T2"], "prompt": "Ler testes", "agentsStates": [:]]])
        h.transport.notify("turn/completed", ["threadId": "T1", "turn": ["id": "U1", "status": "completed", "items": []]])
        let events = try await collector.value
        #expect(events.contains(.subagent(SubagentInfo(id: "S1", title: "Ler testes", status: .running))))
        #expect(events.contains(.subagent(SubagentInfo(id: "S1", title: "Ler testes", status: .completed))))
    }

    @Test func disconnectStopsLocalServerWithoutLogout() async {
        let h = Harness()
        _ = await h.connector.currentState()
        #expect(await h.connector.disconnect() == .disconnected)
        #expect(h.transport.sent("account/logout").isEmpty)
    }

    @Test func descriptorDeclaresNoRailEntry() {
        #expect(Harness().connector.descriptor.navigation == .none)
        #expect(Harness().connector.descriptor.displayName == "Codex (OpenAI)")
    }
}
