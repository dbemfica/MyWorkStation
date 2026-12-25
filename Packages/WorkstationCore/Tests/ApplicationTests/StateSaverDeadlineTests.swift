import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

/// Uma resposta longa muda o estado sem parar. A gravação não pode esperar o fim dela, ou uma queda perderia o turno.
@MainActor
@Suite("Prazo máximo da gravação")
struct StateSaverDeadlineTests {
    private func saver(_ store: GatedPersistence, delay: Duration, maxDelay: Duration) -> StateSaver {
        StateSaver(store: store, delay: delay, maxDelay: maxDelay) {
            PersistedState(sessions: [], selectedSessionID: nil, preferences: Preferences())
        }
    }

    @Test("mudanças sem pausa são gravadas antes de pararem")
    func continuousChangesAreSaved() async {
        let store = GatedPersistence()
        // Sem o prazo máximo, a primeira gravação só viria um minuto depois da última mudança.
        let saver = saver(store, delay: .seconds(60), maxDelay: .milliseconds(30))
        for _ in 0..<1000 where store.saved.count < 2 {
            saver.markDirty()
            try? await Task.sleep(for: .milliseconds(3))
        }
        #expect(store.saved.count >= 2, "cada nova espera também tem prazo")
        #expect(saver.committed > 0)
    }

    @Test("rajada curta continua em uma gravação")
    func shortBurstIsOneWrite() async {
        let store = GatedPersistence()
        let saver = saver(store, delay: .milliseconds(40), maxDelay: .seconds(60))
        for _ in 0..<100 { saver.markDirty() }
        for _ in 0..<600 where saver.committed != saver.revision { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(saver.committed == saver.revision)
        #expect(store.saved.count == 1)
    }
}
