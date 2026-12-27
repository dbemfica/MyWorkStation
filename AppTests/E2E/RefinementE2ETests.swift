import AppKit
@testable import Application
import Domain
import Testing

/// A oferta no compositor, o cartão, a aba e a confirmação só se ligam na tela montada; as regras têm testes unitários.
extension AppFlowTests {
    private func pickIssue(_ app: HeadlessApp) async throws -> SessionID {
        try await app.connect("Agente simulado")
        try await app.connect("GitHub")
        try await app.press("Agentes")
        let sessions = app.model.sessions
        let id = try #require(sessions.selectedSessionID)
        sessions.mutate(id) { $0.workingDirectory = "/projeto-sintetico" }
        #expect(app.button("Refinar antes de executar") == nil)
        try await app.type("Implemente #issue/102")
        try await app.waitUntil("issue na lista") { app.text(containing: "#102 Renovar token expirado") != nil }
        try await app.key(.enter)
        try await app.waitUntil("citação") { app.composer?.string == "Implemente #102 " }
        return id
    }

    @Test("do menu # à especificação aprovada")
    func refinesAndImplements() async throws {
        try await HeadlessApp.run { app in
            let sessions = app.model.sessions
            let id = try await pickIssue(app)
            try await app.press("Refinar antes de executar")
            try await app.wait("etiqueta") { app.element(id: "composer-refining-badge") }
            try await app.waitUntil("aprovação disponível") { app.button("Aprovar e implementar") != nil && sessions.canApproveRefinement(id) }
            #expect(app.element(id: "plan-decision") == nil)
            #expect(app.text(containing: "Revisão 1") != nil)

            try await app.press("Ver refinamento")
            try await app.wait("aba") { app.element(id: "refinement-panel") }

            try await app.press("Continuar refinando")
            try await app.type("Inclua testes")
            try await app.key(.enter)
            // Rolar não é o assunto daqui, e a conversa às vezes deixa de seguir o fim (veja `followsBlocksFromTheEnd`):
            // o teste volta ao fim como a pessoa faria.
            try await app.waitUntil("segunda revisão") {
                app.button("Ir para o fim").map { _ = $0.press() }
                return app.button("Aprovar e implementar") != nil && app.text(containing: "Revisão 2") != nil && sessions.canApproveRefinement(id)
            }
            try await app.press("Aprovar e implementar")
            try await app.waitUntil("implementação") { sessions.session(id)?.refinement?.phase == .finished }
            try await app.waitUntil("sem cartão nem etiqueta") {
                app.element(id: "refinement-card") == nil && app.element(id: "composer-refining-badge") == nil
            }
        }
    }

    @Test("cancelar pela etiqueta pede confirmação")
    func cancellingFromTheBadgeAsksFirst() async throws {
        try await HeadlessApp.run { app in
            let sessions = app.model.sessions
            let id = try await pickIssue(app)
            try await app.press("Refinar antes de executar")
            try await app.waitUntil("aprovação disponível") { app.button("Aprovar e implementar") != nil && sessions.canApproveRefinement(id) }
            try await app.press("Sair do refinamento")
            #expect(sessions.session(id)?.isRefining == true)
            // Os botões de um alerta só respondem numa janela à vista: aqui basta que ele apareça.
            try await app.wait("confirmação") { app.button("Encerrar refinamento") }
            app.model.cancelConfirmedRefinement()
            try await app.waitUntil("cancelado") { sessions.session(id)?.refinement?.phase == .cancelled }
            try await app.waitUntil("sem cartão") { app.element(id: "refinement-card") == nil }
            #expect(sessions.session(id)?.isPlanning == false)
        }
    }

    /// Só a tela montada liga o botão do cartão à folha, e a prévia calculada ao botão que grava.
    @Test("atualizar o card mostra a prévia e só grava depois da confirmação")
    func updatesTheCardFromTheSheet() async throws {
        try await HeadlessApp.run { app in
            let sessions = app.model.sessions
            let id = try await pickIssue(app)
            let service = try #require(app.model.composition.simulatedGitHub)
            try await app.press("Refinar antes de executar")
            try await app.waitUntil("aprovação disponível") { app.button("Aprovar e implementar") != nil && sessions.canApproveRefinement(id) }
            try await app.press("Atualizar card original")
            try await app.wait("aviso de repositório público") { app.text(containing: "O repositório é público") }
            try await app.wait("linha da diferença") { app.text(containing: "Entrou: ### Requisitos funcionais") }
            #expect(service.writes.isEmpty)
            try await app.press("Gravar no card")
            try await app.waitUntil("gravação") { sessions.session(id)?.refinement?.publication?.revision == 1 }
            #expect(service.writes.count == 1)
            try await app.waitUntil("folha fechada") { app.element(id: "refinement-publishing") == nil }
        }
    }

    @Test("digitar não refaz o cartão nem a aba do refinamento")
    func typingDoesNotRefreshTheRefinement() async throws {
        try await HeadlessApp.run { app in
            defer { BodyCounter.counts = nil }
            let sessions = app.model.sessions
            let id = try await pickIssue(app)
            BodyCounter.counts = [:]
            try await app.press("Refinar antes de executar")
            try await app.waitUntil("aprovação disponível") { app.button("Aprovar e implementar") != nil && sessions.canApproveRefinement(id) }
            try await app.press("Ver refinamento")
            try await app.wait("especificação na aba") { app.element(id: "refinement-panel") }
            for view in ["RefinementCardView", "RefinementPanel"] { #expect((BodyCounter.counts?[view] ?? 0) > 0, "\(view) não foi contada") }
            try await app.type("a")
            app.window.contentView?.layoutSubtreeIfNeeded()
            BodyCounter.counts = [:]
            for _ in 0..<5 {
                try await app.type("a")
                app.window.contentView?.layoutSubtreeIfNeeded()
            }
            #expect(BodyCounter.counts == [:])
        }
    }
}
