import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

/// A gravação sai do ator principal sem perder a última versão, mesmo com escrita lenta ou falha.
@MainActor
@Suite("Gravação do estado")
struct StateSaverTests {
    /// Estado mínimo: o rascunho identifica a versão gravada.
    final class Box {
        var draft = ""
        var pending: String?
        var captures = 0
        var failures = 0
    }

    private func saver(_ store: GatedPersistence, _ box: Box, delay: Duration = .milliseconds(5)) -> StateSaver {
        let session = AgentSession(title: "S", project: "P", selection: AgentSelection(providerID: ConnectorID("fake"), modelID: "m"))
        let saver = StateSaver(store: store, delay: delay) {
            if let text = box.pending { box.draft += text; box.pending = nil }
        } capture: {
            box.captures += 1
            var copy = session
            copy.draft = box.draft
            return PersistedState(sessions: [copy], selectedSessionID: nil, preferences: Preferences())
        }
        saver.onFailure = { box.failures += 1 }
        return saver
    }

    private func change(_ saver: StateSaver, _ box: Box, _ text: String) {
        box.draft = text
        saver.markDirty()
    }

    private func drafts(_ store: GatedPersistence) -> [String] { store.saved.map { $0.sessions[0].draft } }

    private func wait(_ what: Comment, _ condition: () -> Bool) async {
        for _ in 0..<600 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(condition(), what)
    }

    @Test("mudanças próximas viram uma gravação, fora da thread principal")
    func burstsBecomeOneWrite() async {
        let store = GatedPersistence(), box = Box()
        let saver = saver(store, box, delay: .milliseconds(40))
        for i in 0..<100 { change(saver, box, "v\(i)") }
        await wait("gravar") { saver.committed == saver.revision }
        #expect(drafts(store) == ["v99"])
        #expect(box.captures == 1)
        #expect(!store.savedOnMain)
    }

    @Test("com uma escrita em curso, a próxima leva só a versão mais nova")
    func newestVersionFollowsASlowWrite() async {
        let store = GatedPersistence(gated: true), box = Box()
        let saver = saver(store, box)
        change(saver, box, "A")
        await wait("A em curso") { store.started == 1 }
        change(saver, box, "B")
        change(saver, box, "C")
        // A interface continua livre com a escrita segura.
        #expect(box.draft == "C")
        store.release()
        await wait("segunda escrita") { store.started == 2 }
        store.release()
        await wait("gravar C") { saver.committed == saver.revision }
        #expect(drafts(store) == ["A", "C"])
        #expect(store.maxActive == 1)
    }

    @Test("falha avisa, não repete sozinha e a próxima mudança grava a versão nova")
    func failureWaitsForTheNextChange() async {
        let store = GatedPersistence(), box = Box()
        store.failNext(1)
        let saver = saver(store, box)
        change(saver, box, "A")
        await wait("falha") { box.failures == 1 }
        #expect(store.started == 1)
        #expect(saver.committed < saver.revision)
        change(saver, box, "B")
        await wait("gravar B") { saver.committed == saver.revision }
        #expect(drafts(store) == ["B"])
    }

    @Test("encerrar grava o texto em trânsito sem esperar o intervalo")
    func drainSavesPendingText() async {
        let store = GatedPersistence(), box = Box()
        let saver = saver(store, box, delay: .seconds(60))
        change(saver, box, "Resposta")
        box.pending = " completa"
        #expect(await saver.drain())
        #expect(drafts(store).last == "Resposta completa")
        #expect(saver.committed == saver.revision)
    }

    @Test("mudança durante a espera do encerramento também é gravada")
    func drainRepeatsWhenTheStateChanges() async {
        let store = GatedPersistence(gated: true), box = Box()
        let saver = saver(store, box, delay: .seconds(60))
        change(saver, box, "A")
        async let done = saver.drain()
        await wait("primeira escrita") { store.started == 1 }
        change(saver, box, "B")
        store.release()
        await wait("segunda escrita") { store.started == 2 }
        store.release()
        #expect(await done)
        #expect(drafts(store) == ["A", "B"])
    }

    @Test("encerrar tenta de novo uma vez; duas falhas são informadas e a versão continua pendente")
    func drainReportsRepeatedFailure() async {
        let store = GatedPersistence(), box = Box()
        let saver = saver(store, box, delay: .seconds(60))
        change(saver, box, "A")
        store.failNext(1)
        #expect(await saver.drain())
        #expect(drafts(store) == ["A"])

        change(saver, box, "B")
        store.failNext(2)
        #expect(await saver.drain() == false)
        #expect(saver.committed < saver.revision)
        #expect(await saver.drain())
        #expect(drafts(store).last == "B")
    }

    @Test("um estado que muda sem parar não impede o encerramento")
    func drainIsBounded() async {
        let store = GatedPersistence()
        var saver: StateSaver!
        saver = StateSaver(store: store, delay: .seconds(60), prepare: { saver.markDirty() }) {
            PersistedState(sessions: [], selectedSessionID: nil, preferences: Preferences())
        }
        saver.markDirty()
        #expect(await saver.drain())
        #expect(store.saved.count <= 5)
    }
}
