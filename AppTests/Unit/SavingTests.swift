import AppKit
import Testing
import Domain
import Application
import TestSupport

/// Ligação do modelo com a gravação em segundo plano, o encerramento e a limpeza de painéis.
@MainActor
@Suite("Gravação e encerramento do app")
struct SavingTests {
    private func make(_ store: GatedPersistence) async -> AppModel {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let model = AppModel(options: LaunchOptions(uiTesting: true, simulated: true, store: store))
        await model.start()
        return model
    }

    @Test("sair grava o rascunho que ainda esperava o intervalo")
    func quittingSavesTheLatestDraft() async throws {
        let store = GatedPersistence()
        let model = await make(store)
        let id = try #require(model.sessions.selectedSessionID)
        model.sessions.updateDraft(id, "texto recente")
        #expect(await model.prepareToQuit { .cancel })
        #expect(store.saved.last?.sessions.first?.draft == "texto recente")
        #expect(store.saved.last?.preferences.lastSelection == model.sessions.selectedSession?.selection)
        #expect(!store.savedOnMain)
    }

    @Test("falha ao sair pergunta: tentar de novo grava, sair sem salvar encerra e cancelar mantém o app")
    func quitFailureAsks() async throws {
        let store = GatedPersistence()
        let model = await make(store)
        #expect(await model.prepareToQuit { .cancel })

        for (choice, quits) in [(AppModel.QuitChoice.quitWithoutSaving, true), (.cancel, false)] {
            var asked = 0
            store.failNext(2)
            #expect(await model.prepareToQuit { asked += 1; return choice } == quits)
            #expect(asked == 1)
        }
        var asked = 0
        let before = store.saved.count
        store.failNext(3)
        #expect(await model.prepareToQuit { asked += 1; return .retry })
        #expect(asked == 1)
        #expect(store.saved.count == before + 1)
    }

    @Test("o encerramento espera a gravação e responde uma vez")
    func terminationWaitsForTheSave() async throws {
        let store = GatedPersistence(gated: true)
        let model = await make(store)
        let quitGuard = QuitGuard()
        var replies: [Bool] = []
        quitGuard.reply = { replies.append($0) }
        #expect(quitGuard.applicationShouldTerminate(NSApplication.shared) == .terminateNow)
        quitGuard.model = model
        #expect(quitGuard.applicationShouldTerminate(NSApplication.shared) == .terminateLater)
        #expect(quitGuard.applicationShouldTerminate(NSApplication.shared) == .terminateLater)
        try await TestModel.waitUntil("escrita iniciada") { store.started >= 1 }
        #expect(replies.isEmpty)
        for _ in 0..<10 { store.release() }
        try await TestModel.waitUntil("resposta") { !replies.isEmpty }
        #expect(replies == [true])
    }

    @Test("digitar não mexe nos painéis; excluir a sessão fecha o painel e as abas dela")
    func panelsAreReleasedOnlyOnRemoval() async throws {
        let model = await make(GatedPersistence())
        let kept = try #require(model.sessions.selectedSessionID)
        let removed = model.sessions.createSession()
        model.panels.open(.terminal, in: removed)
        model.panels.open(.session(removed), in: kept)
        var panelChanges = 0
        let previous = model.panels.onChange
        model.panels.onChange = { panelChanges += 1; previous?() }

        for i in 0..<10 { model.sessions.updateDraft(kept, "letra \(i)") }
        #expect(panelChanges == 0)
        model.sessions.deleteSession(removed)
        #expect(model.panels.states[removed] == nil)
        #expect(!model.panels.state(for: kept).tabs.contains(.session(removed)))
        #expect(model.preferences.sidePanels[removed.rawValue.uuidString] == nil)
    }
}
