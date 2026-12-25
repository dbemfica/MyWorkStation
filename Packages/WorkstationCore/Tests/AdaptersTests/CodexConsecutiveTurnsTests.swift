import Foundation
import Testing
import Domain
import Application
@testable import Adapters

/// O auxiliar `CodexActivityTests.run` simula o servidor num turno. Num segundo turno da mesma
/// thread, ele não pode emitir notificações antes do `turn/start` desse turno: sem rota aberta, o
/// conector descarta o `turn/completed` e o fluxo nunca termina, o que travava a suíte inteira.
@Suite("Codex: turnos seguidos no servidor simulado")
struct CodexConsecutiveTurnsTests {
    @Test func secondTurnNotificationsWaitForItsOwnStart() async throws {
        let h = CodexConnectorTests.Harness()
        let thread: JSONValue = ["thread": ["id": "T1"]]
        let done: JSONValue = ["method": "turn/completed",
                               "params": ["threadId": "T1", "turn": ["id": "U1", "status": "completed", "items": []]]]
        // O segundo `thread/start` fica sem resposta até o teste liberar, para fixar a ordem da corrida.
        // `JSONValue?.none`: o literal `nil` viraria `JSONValue.null`, que é uma resposta.
        h.transport.on("thread/start") { [weak transport = h.transport] _, _ in
            (transport?.sent("thread/start").count ?? 0) > 1 ? JSONValue?.none : thread
        }
        let helper = CodexActivityTests()
        _ = try await helper.run(h, notifications: [done])

        let second = Task { try await helper.run(h, notifications: [done]) }
        await h.transport.waitFor("thread/start", count: 2)
        try await Task.sleep(for: .milliseconds(100))
        let requestID = try #require(h.transport.sent("thread/start").last?["id"])
        h.transport.emit(["jsonrpc": "2.0", "id": requestID, "result": thread])

        // Se as notificações se perderam, encerra o transporte para o teste falhar em vez de travar.
        let watchdog = Task { try await Task.sleep(for: .seconds(5)); h.transport.close() }
        let events = try await second.value
        watchdog.cancel()
        #expect(events.last == .completed)
    }
}
