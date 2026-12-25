import Foundation
import Testing
import Domain
import Application
@testable import Adapters

/// Amostras sintéticas nos formatos gravados de cada CLI.
@Suite("Contexto e tokens via ACP")
struct ACPUsageTests {
    // MARK: Contas

    @Test func inputWithoutCacheIsKeptAsReported() {
        let usage = ACPUsage.tokens(["inputTokens": 100, "outputTokens": 20, "cachedReadTokens": 50, "cachedWriteTokens": 0,
                                     "thoughtTokens": 8, "totalTokens": 170])
        #expect(usage == TokenUsage(inputTokens: 100, cachedInputTokens: 50, outputTokens: 20, reasoningTokens: 8))
    }

    /// Há CLI que soma o cache na entrada; o total mostra qual foi a conta.
    @Test func inputThatIncludesCacheIsSplit() {
        let usage = ACPUsage.tokens(["inputTokens": 100, "outputTokens": 20, "cachedReadTokens": 60, "cachedWriteTokens": 30, "totalTokens": 120])
        #expect(usage == TokenUsage(inputTokens: 10, cachedInputTokens: 60, cacheWriteTokens: 30, outputTokens: 20))
        #expect(usage?.totalTokens == 120)
    }

    @Test func reasoningCountedApartJoinsTheOutput() {
        let usage = ACPUsage.tokens(["inputTokens": 100, "outputTokens": 20, "thoughtTokens": 8, "totalTokens": 128])
        #expect(usage == TokenUsage(inputTokens: 100, outputTokens: 28, reasoningTokens: 8))
    }

    @Test func emptyUsageIsIgnored() {
        #expect(ACPUsage.tokens(nil) == nil)
        #expect(ACPUsage.tokens(["inputTokens": 0, "outputTokens": 0, "totalTokens": 0]) == nil)
    }

    // MARK: Turno

    private let locator = ExecutableLocator(isExecutable: { $0.hasPrefix("/mock/") }, loginShellPath: { nil }, processPath: "/mock", home: "/mock")

    private func usages(_ agent: any AgentRuntimePort, ref: String? = nil) async throws -> [TokenUsage] {
        let request = AgentTurnRequest(sessionID: SessionID(), providerSessionRef: ref, text: "Oi",
                                       selection: AgentSelection(providerID: agent.providerID, modelID: ""),
                                       context: [], workingDirectory: "/synthetic")
        var usages: [TokenUsage] = [], last: AgentEvent?
        for try await event in agent.startTurn(request) {
            if case .usageUpdated(let usage) = event { usages.append(usage) }
            last = event
        }
        #expect(last == .completed)
        return usages
    }

    private func script(_ updates: [JSONValue], usage: JSONValue) -> FakeLineTransport {
        let transport = FakeLineTransport()
        transport.on("initialize", result: ["protocolVersion": 1, "agentCapabilities": ["loadSession": true]])
        transport.on("session/new", result: ["sessionId": "s1", "configOptions": [
            ["id": "mode", "category": "mode", "currentValue": "default", "options": [["value": "default"]]]]])
        transport.on("session/load", result: [:])
        transport.on("session/prompt") { _, _ in
            for update in updates { transport.notify("session/update", ["sessionId": "s1", "update": update]) }
            return ["stopReason": "end_turn", "usage": usage]
        }
        return transport
    }

    private final class Queue: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [FakeLineTransport]
        init(_ items: [FakeLineTransport]) { self.items = items }
        func next() -> FakeLineTransport { lock.withLock { items.removeFirst() } }
    }

    private func agent(_ cli: AgentCLI, _ transports: [FakeLineTransport]) -> ACPAgentConnector {
        let queue = Queue(transports)
        return ACPAgentConnector(cli, locator: locator, runner: RecordingCommandRunner(),
                                 transportFactory: { _, _, _ in queue.next() }, openTerminal: { _ in })
    }

    /// O Antigravity abre o turno com `used: 0`, que zeraria o medidor, e soma o turno a cada chamada.
    @Test func antigravityReportsContextAndTokensDuringTheTurn() async throws {
        let turn: JSONValue = ["inputTokens": 100, "outputTokens": 20, "cachedReadTokens": 0, "totalTokens": 120]
        let end: JSONValue = ["inputTokens": 150, "outputTokens": 30, "cachedReadTokens": 90, "totalTokens": 270]
        let transport = script([
            ["sessionUpdate": "usage_update", "used": 0, "size": 1000],
            ["sessionUpdate": "usage_update", "used": 120, "size": 1000, "_meta": ["antigravity": ["turnUsage": turn]]],
        ], usage: end)
        #expect(try await usages(agent(.antigravity, [transport])) == [
            TokenUsage(inputTokens: 100, outputTokens: 20, contextTokens: 120, contextWindow: 1000),
            TokenUsage(inputTokens: 150, cachedInputTokens: 90, outputTokens: 30, contextTokens: 120, contextWindow: 1000)])
    }

    private func openCode(cost: Double) -> FakeLineTransport {
        script([["sessionUpdate": "usage_update", "used": 40, "size": 500, "cost": ["amount": .number(cost), "currency": "USD"]]],
               usage: ["inputTokens": 30, "outputTokens": 10, "totalTokens": 40])
    }

    /// O custo do protocolo é o acumulado da sessão; o app guarda o de cada turno.
    @Test func sessionCostBecomesTurnCost() async throws {
        let agent = agent(.openCode, [openCode(cost: 0.25), openCode(cost: 0.75)])
        #expect(try await usages(agent).last == TokenUsage(inputTokens: 30, outputTokens: 10, contextTokens: 40, contextWindow: 500, costUSD: 0.25))
        #expect(try await usages(agent, ref: "s1").last?.costUSD == 0.5)
    }

    /// Sem o acumulado anterior, o custo do turno é desconhecido; o seguinte já pode ser calculado.
    @Test func resumedSessionWithUnknownCostDoesNotGuess() async throws {
        let agent = agent(.openCode, [openCode(cost: 3), openCode(cost: 3.5)])
        #expect(try await usages(agent, ref: "s1").last?.costUSD == nil)
        #expect(try await usages(agent, ref: "s1").last?.costUSD == 0.5)
    }

    /// O Copilot acumula os tokens por processo, e o app abre um processo por turno: o número é o do turno.
    @Test func copilotReportsContextAndTurnTokens() async throws {
        let transport = script([["sessionUpdate": "usage_update", "used": 60, "size": 200]],
                               usage: ["inputTokens": 100, "outputTokens": 20, "cachedReadTokens": 60, "totalTokens": 120])
        let agent = GitHubCopilotConnector(locator: locator, transportFactory: { _, _, _ in transport },
                                           openTerminal: { _ in })
        #expect(try await usages(agent) == [
            TokenUsage(contextTokens: 60, contextWindow: 200),
            TokenUsage(inputTokens: 40, cachedInputTokens: 60, outputTokens: 20, contextTokens: 60, contextWindow: 200)])
        #expect(agent.runtimeCapabilities.tokenUsage)
    }

    @Test func agentsDeclareTokenUsage() {
        #expect(agent(.antigravity, []).runtimeCapabilities.tokenUsage)
        #expect(agent(.openCode, []).runtimeCapabilities.tokenUsage)
    }
}
