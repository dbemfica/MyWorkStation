import Foundation
import Synchronization
import Testing
import Domain
@testable import Application

/// Gravação que precisa terminar antes de o app seguir.
@MainActor
@Suite("Gravação antes de enviar")
struct StateCommitTests {
    private final class Store: PersistencePort, @unchecked Sendable {
        let titles = Mutex<[String]>([])
        let fails: Bool
        init(fails: Bool = false) { self.fails = fails }
        func load() -> PersistenceLoadResult { .empty }
        func save(_ state: PersistedState) throws {
            if fails { throw CocoaError(.fileWriteOutOfSpace) }
            titles.withLock { $0.append(state.sessions.first?.title ?? "") }
        }
    }

    private func state(_ title: String) -> PersistedState {
        PersistedState(sessions: [AgentSession(title: title, project: "P", selection: AgentSelection(providerID: ConnectorID("a"), modelID: "m"))],
                       selectedSessionID: nil, preferences: Preferences())
    }

    @Test("grava na hora o que mudou, sem esperar o intervalo, e não repete o que já está salvo")
    func commitsNow() async {
        let store = Store()
        var title = "um"
        let saver = StateSaver(store: store, delay: .seconds(60)) { self.state(title) }
        saver.markDirty()
        #expect(await saver.commit())
        #expect(await saver.commit())
        title = "dois"
        saver.markDirty()
        #expect(await saver.commit())
        #expect(store.titles.withLock { $0 } == ["um", "dois"])
        #expect(saver.committed == saver.revision)
    }

    @Test("informa quando não conseguiu gravar")
    func reportsFailure() async {
        let saver = StateSaver(store: Store(fails: true), delay: .seconds(60)) { self.state("um") }
        saver.markDirty()
        #expect(await saver.commit() == false)
        #expect(saver.committed < saver.revision)
    }
}
