import AppKit
import Testing
import Domain

/// Fluxos que dependem da tela montada; cada teste diz por que o unitário não basta. O resto fica no pacote ou em
/// `AppTests/Unit`.
@MainActor
@Suite("Fluxos do app", .serialized)
struct AppFlowTests {
    /// Prova a ligação entre as teclas do editor, o rascunho e a conversa mostrada.
    @Test("conectar o agente, escrever com Shift + Enter, enviar e ver a resposta")
    func sendsToTheSimulatedAgent() async throws {
        try await HeadlessApp.run { app in
            try await app.connect("Agente simulado")
            try await app.press("Agentes")
            try await app.type("Primeira linha")
            try await app.key(.enter, .shift)
            try await app.type("segunda linha")
            #expect(app.composer?.string == "Primeira linha\nsegunda linha")

            try await app.key(.enter)
            try await app.wait("resposta simulada") { app.text(containing: "Nenhum serviço real") }
            try await app.waitUntil("compositor vazio") { app.composer?.string == "" }
        }
    }

    /// A confirmação é uma folha: só a tela montada prova que ela aparece e o que cada botão faz.
    @Test("fechar issue pede confirmação: cancelar mantém aberta, confirmar fecha")
    func closingAnIssueAsksForConfirmation() async throws {
        try await HeadlessApp.run { app in
            try await app.connect("Serviço simulado")
            try await app.press("Execuções simuladas")
            try await app.press("Fechar issue #1")
            try await app.wait("destino na confirmação") { app.text(containing: "simulado/projeto#1") }
            app.expectInvisible()
            try await app.press("Cancelar")
            try await app.waitUntil("confirmação fechada") { app.button("Confirmar") == nil }
            #expect(app.button("Fechar issue #1") != nil)

            try await app.press("Fechar issue #1")
            try await app.press("Confirmar")
            try await app.wait("issue fechada") { app.button("Reabrir issue #1") }
        }
    }

    /// Prova que a `RootView` monta e que cada destino do trilho está ligado à sua tela.
    @Test("sem conectores, o app monta e cada destino do trilho abre a sua tela")
    func everyNativeDestinationOpens() async throws {
        try await HeadlessApp.run { app in
            for label in ["Agentes", "Entrada", "Git", "Uso", "Configurações"] { #expect(app.button(label) != nil, "\(label) no trilho") }
            #expect(app.button("Quadro simulado") == nil)
            try await app.press("Git")
            try await app.wait("tela Git") { app.button("Abrir repositório") }
            try await app.press("Uso")
            try await app.wait("tela Uso") { app.first { $0.role == NSAccessibility.Role(rawValue: "AXHeading") && $0.label == "Uso" } }
            try await app.press("Entrada")
            try await app.wait("tela Entrada") { app.button("Menções") }
            try await app.press("Configurações")
            try await app.wait("tela Configurações") { app.button("Conectar Serviço simulado") }
            try await app.press("Agentes")
            try await app.wait("compositor") { app.composer }
        }
    }

    /// Posição e agrupamento dos controles só existem depois do layout.
    @Test("compositor vazio: anexo, ditado e envio numa linha abaixo da escrita, junto das configurações do agente")
    func composerGroupsItsControls() async throws {
        try await HeadlessApp.run { app in
            let container = try await app.wait("compositor") { app.element(id: "composer-container") }
            let inside = container.subtree
            func item(_ name: String, _ match: @escaping (Element) -> Bool) throws -> Element { try #require(inside.first(where: match), "\(name) dentro do compositor") }
            let editor = try item("editor") { $0.identifier == "composer" }.frame
            let attachment = try item("anexo") { $0.label == "Anexar arquivos ou imagens" }.frame
            let microphone = try item("ditado") { $0.identifier == "dictation-toggle" }.frame
            let send = try item("envio") { $0.isButton && $0.label == "Enviar" }.frame
            // Coordenadas do AppKit: a origem fica embaixo.
            #expect(editor.height <= 40)
            #expect(attachment.maxY < editor.minY)
            #expect(attachment.midX < microphone.midX)
            #expect(abs(attachment.midY - send.midY) <= 4)

            let settings = try item("configurações") { $0.identifier == "composer-settings" }.subtree
            #expect(settings.contains { $0.label == "Modo de permissão" })
            #expect(settings.contains { $0.isButton && $0.label == "Selecionar agente e modelo" })
            #expect(app.element(id: "Gerenciar contexto") == nil)
            #expect(app.text(containing: "Sem contexto anexado") == nil)
        }
    }

    /// Quem abre e fecha o menu é o estado da view, conforme o cursor no editor.
    @Test("menu / abre ao digitar, Esc fecha sem mudar o texto e Enter executa o comando")
    func slashMenuFiltersAndRuns() async throws {
        try await HeadlessApp.run { app in
            try await app.connect("Agente simulado")
            try await app.press("Agentes")
            try await app.type("oi")
            try await app.key(.enter)
            try await app.wait("resposta simulada") { app.text(containing: "Nenhum serviço real") }
            try await app.waitUntil("compositor vazio") { app.composer?.string == "" }

            try await app.type("/cle")
            try await app.wait("menu com /clear") { app.first { $0.identifier == "composer-menu-item" && $0.label.hasPrefix("/clear") } }
            try await app.key(.escape)
            try await app.waitUntil("menu fechado") { app.element(id: "composer-menu") == nil }
            #expect(app.composer?.string == "/cle")

            try await app.type("a")
            try await app.wait("menu reaberto") { app.element(id: "composer-menu") }
            try await app.key(.enter)
            try await app.wait("divisória de sessão nova") { app.element(id: "new-session-divider") }
            try await app.waitUntil("compositor vazio") { app.composer?.string == "" }
        }
    }

    /// Expandir é estado da view, e a preferência precisa chegar à conversa já montada.
    @Test("ação do agente expande e mostra o código de saída; ocultar ações a tira da conversa")
    func activityExpandsAndCanBeHidden() async throws {
        try await HeadlessApp.run { app in
            try await app.connect("Agente simulado")
            try await app.press("Agentes")
            try await app.type("rodar testes")
            try await app.key(.enter)
            try await app.wait("resposta simulada") { app.text(containing: "Nenhum serviço real") }

            try await app.press("Ações do agente: 1 comando")
            try await app.press("Comando: echo ok")
            try await app.wait("código de saída") { app.text(containing: "Código de saída: 0") }

            app.model.updatePreferences { $0.hideToolCalls = true }
            try await app.waitUntil("ações ocultas") { app.button("Ações do agente: 1 comando") == nil }
            #expect(app.text(containing: "Nenhum serviço real") != nil)
        }
    }

    /// Prova que fechar a aba na tela não encerra o shell da sessão.
    @Test("fechar a aba do terminal esconde o painel, e a saída volta ao reabrir")
    func terminalKeepsItsOutput() async throws {
        try await HeadlessApp.run { app in
            try await app.press("Mostrar painel lateral")
            @MainActor func output(_ text: String) -> Bool { app.element(id: "terminal-output")?.value.contains(text) == true }
            try await app.waitUntil("terminal aberto") { output("Terminal simulado") }
            try await app.fill("terminal-input", "ls", submit: true)
            try await app.waitUntil("saída do comando") { output("saída simulada de ls") }

            try await app.press("Fechar aba Terminal")
            try await app.waitUntil("painel escondido") { app.element(id: "side-panel") == nil }
            try await app.press("Mostrar painel lateral")
            try await app.waitUntil("saída preservada") { output("saída simulada de ls") }
            // O segundo comando prova que é o mesmo shell: encerrá-lo ao fechar a aba apagaria a primeira saída.
            try await app.fill("terminal-input", "pwd", submit: true)
            try await app.waitUntil("saída do segundo comando") { output("saída simulada de pwd") }
            #expect(output("saída simulada de ls"))
        }
    }

    /// A seleção da linha e o campo do comentário são estado da folha de mudanças.
    @Test("comentário numa linha das mudanças vira citação no compositor")
    func lineCommentBecomesAQuote() async throws {
        try await HeadlessApp.run { app in
            try await app.connect("Agente simulado")
            _ = try await app.model.workspace.createSessionInWorktree(from: "/sintetico/repo", project: "repo", branch: "sessao/teste")
            try await app.press("Agentes")
            try await app.type("mude o total")
            try await app.key(.enter)
            try await app.wait("resposta simulada") { app.text(containing: "para \"mude o total\"") }
            let id = try #require(app.model.sessions.selectedSessionID)
            await app.model.sessions.waitUntilIdle(id)

            app.model.workspaceSheet = .changes(id, .session)
            try await app.wait("arquivo alterado") { app.first { $0.isButton && $0.label.hasPrefix("Exemplo.swift, alterado") } }
            #expect(app.first { $0.isButton && $0.label.hasPrefix("Notas.md, novo") } != nil)
            let line = try await app.wait("linha adicionada") { app.first { $0.isButton && $0.label.hasPrefix("Adicionada, linha 2: let total = 2") } }
            #expect(line.press())
            try await app.fill("line-comment", "por que 2?")
            try await app.press("Citar")
            try await app.press("Fechar")
            try await app.waitUntil("mudanças fechadas") { app.element(id: "changes-view") == nil }
            try await app.wait("citação no compositor") { app.text(containing: "Citação: Exemplo.swift:2") }
        }
    }

    /// O rótulo do card e as ações dele só existem na view montada. O menu de contexto fica de fora: abriria uma janela.
    @Test("card da sessão mostra a aprovação pendente, não tem lixeira, e excluir pede confirmação")
    func sessionCardShowsStatusAndDeletesWithConfirmation() async throws {
        try await HeadlessApp.run { app in
            try await app.connect("Agente simulado")
            try await app.press("Agentes")
            try await app.type("aprovar tarefa")
            try await app.key(.enter)
            let card = try await app.wait("aprovação no card") {
                app.first { $0.isButton && $0.label.hasPrefix("aprovar tarefa,") && $0.label.contains("Aprovação") }
            }
            #expect(app.button("Excluir sessão aprovar tarefa") == nil)
            #expect(Set(card.actions.map(\.name)) == ["Detalhes da sessão", "Excluir sessão"])
            let delete = try #require(card.actions.first { $0.name == "Excluir sessão" })
            #expect(delete.handler?() == true)
            #expect(app.model.sessionToDelete?.title == "aprovar tarefa")
            #expect(app.model.sessions.sessions.contains { $0.title == "aprovar tarefa" })
            app.model.sessionToDelete = nil

            try await app.press("Recusar")
            try await app.wait("resposta à recusa") { app.text(containing: "comando recusado") }
        }
    }
}
