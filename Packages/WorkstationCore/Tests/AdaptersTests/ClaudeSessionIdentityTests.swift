import Foundation
import Testing
import Domain
import Application
@testable import Adapters

/// O processo aberto só serve à conversa nativa que o app pediu: `/clear`, editar uma mensagem e voltar de outro
/// agente pedem outra, e continuar no mesmo processo traria de volta o que foi limpo.
@Suite("Conversa nativa do Claude Code")
struct ClaudeSessionIdentityTests {
    private typealias Harness = ClaudeIdleProcessTests.Harness

    private func harness() -> Harness { Harness(idleLimit: .seconds(900), script: ClaudeCodeConnectorTests.replyScript) }

    @Test("sem referência, a conversa é nova mesmo com o processo anterior aberto")
    func aClearedConversationStartsOver() async throws {
        let h = harness()
        try await h.turn()
        try await h.turn(ref: nil)
        #expect(h.spawns.count == 2)
        #expect(h.spawns.first?.transport.closed == true)
        #expect(h.spawns.last?.args.contains("--resume") == false)
        #expect(h.spawns.last?.args.contains("--session-id") == true)
    }

    @Test("outra referência abre a conversa pedida")
    func anotherReferenceIsResumed() async throws {
        let h = harness()
        try await h.turn()
        try await h.turn(ref: "sess-2")
        #expect(h.spawns.count == 2)
        #expect(h.spawns.last?.args.suffix(2) == ["--resume", "sess-2"])
    }

    @Test("bifurcar não continua no processo da conversa de origem")
    func aForkLeavesTheSourceProcess() async throws {
        let h = harness()
        try await h.turn()
        var request = ClaudeCodeConnectorTests.request()
        request.forkFromRef = "sess-1"
        for try await _ in h.connector.startTurn(request) {}
        #expect(h.spawns.count == 2)
        #expect(h.spawns.last?.args.contains("--fork-session") == true)
    }

    @Test("a mesma conversa continua no processo aberto")
    func theSameConversationReusesTheProcess() async throws {
        let h = harness()
        try await h.turn()
        try await h.turn(ref: "sess-1")
        #expect(h.spawns.count == 1)
    }
}
