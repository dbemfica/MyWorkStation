import Foundation
import Testing
@testable import Adapters

@Suite("Processos, localização e JSON-RPC")
struct ProcessInfrastructureTests {
    @Test func locatorPrefersManualPathThenFallsBackToLoginShell() async {
        let existing: Set<String> = ["/custom/codex", "/shellbin/codex"]
        let locator = ExecutableLocator(isExecutable: { existing.contains($0) }, loginShellPath: { "/shellbin" },
                                        processPath: "/usr/bin", home: "/Users/x")
        #expect(await locator.locate("codex", manualPath: "/custom/codex") == .init(path: "/custom/codex", source: .manual))
        #expect(await locator.locate("codex", manualPath: "/missing/codex") == nil)
        #expect(await locator.locate("codex", manualPath: nil) == .init(path: "/shellbin/codex", source: .loginShell))
    }

    @Test func locatorChecksCommonInstallDirectoriesBeforeShell() async {
        let locator = ExecutableLocator(isExecutable: { $0 == "/opt/homebrew/bin/gh" }, loginShellPath: { nil },
                                        processPath: "/usr/bin", home: "/Users/x")
        #expect(await locator.locate("gh", manualPath: nil)?.source == .commonLocation)
    }

    @Test func semanticVersionParsesToolOutput() {
        #expect(SemanticVersion("codex-cli 0.179.0")! > SemanticVersion("0.100.0")!)
        #expect(SemanticVersion("gh version 2.92.0 (2026-04-28)")!.description == "2.92.0")
        #expect(SemanticVersion("sem versão") == nil)
    }

    @Test func processRunnerPassesArgumentsWithoutShellInterpolation() async throws {
        let result = try await ProcessRunner().run("/bin/echo", ["$(whoami)", "; rm -rf /"], workingDirectory: nil, timeout: 5)
        #expect(result.stdout == "$(whoami) ; rm -rf /\n")
    }

    @Test func processRunnerTimesOut() async {
        await #expect(throws: CommandError.timedOut(seconds: 0.2)) {
            try await ProcessRunner().run("/bin/sleep", ["5"], workingDirectory: nil, timeout: 0.2)
        }
    }

    @Test func processRunnerEnvironmentHasNoKeys() async throws {
        let runner = ProcessRunner(environment: EnvironmentSanitizer.sanitize(["PATH": "/usr/bin", "OPENAI_API_KEY": "segredo"]))
        let result = try await runner.run("/usr/bin/env", [], workingDirectory: nil, timeout: 5)
        #expect(!result.stdout.contains("OPENAI_API_KEY"))
    }

    @Test func redactorHidesCredentials() {
        #expect(DiagnosticRedactor.redact("Authorization: Bearer abc.def") == "Authorization: Bearer [oculto]")
        #expect(DiagnosticRedactor.redact("token=ghp_123456789012345678901234") == "token=[oculto]")
        #expect(!DiagnosticRedactor.redact("chave sk-abcdefghijklmnop").contains("abcdefghijklmnop"))
    }

    @Test func jsonRPCCorrelatesResponsesAndRoutesServerMessages() async throws {
        let transport = FakeLineTransport()
        transport.on("ping", result: ["ok": true])
        let client = JSONRPCClient(transport: transport)
        await client.start()
        let messages = await client.messages()
        let result = try await client.request("ping")
        #expect(result["ok"]?.bool == true)
        transport.notify("evento", ["x": 1])
        transport.serverRequest(id: 7, "pergunta", [:])
        var iterator = messages.makeAsyncIterator()
        #expect(await iterator.next() == .notification(method: "evento", params: ["x": 1]))
        #expect(await iterator.next() == .request(id: 7, method: "pergunta", params: [:]))
        try await client.respond(to: 7, result: ["decision": "accept"])
        #expect(transport.sent.last?["id"] == 7)
    }

    @Test func jsonRPCSurfacesErrorsAndClosure() async {
        let transport = FakeLineTransport()
        let client = JSONRPCClient(transport: transport)
        await client.start()
        await #expect(throws: JSONRPCError.self) { try await client.request("desconhecido") }
        transport.close()
        try? await Task.sleep(for: .milliseconds(50))
        await #expect(throws: JSONRPCError.closed) { try await client.request("x") }
    }
}
