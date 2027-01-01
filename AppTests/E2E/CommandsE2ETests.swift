import AppKit
import Testing
import Domain
import Application

/// Só a tela montada mostra a ligação entre a folha, o botão Salvar e a linha da seção, e como a conversa desenha as etapas.
@MainActor
@Suite("E2E: comandos personalizados", .serialized)
struct CommandsE2ETests {
    @Test("o formulário só salva sem erros, e o comando aparece na seção")
    func createsFromSettings() async throws {
        try await HeadlessApp.run { app in
            try await app.press("Configurações")
            try await app.press("Comandos")
            try await app.wait("estado vazio") { app.text(containing: "Nenhum comando personalizado") }
            try await app.press("Novo comando")
            try await app.wait("folha") { app.button("Salvar") }
            #expect(app.button("Salvar")?.isEnabled == false)
            #expect(app.element(id: "command-name-issue") == nil, "o campo vazio não começa com erro")

            try await app.fill("command-name", "clear")
            try await app.wait("erro no campo") { app.text(containing: "/clear é um comando do app") }
            try await app.fill("command-name", "/codereview")
            let sheet = try #require(app.window.heldSheets.first?.contentView)
            // O campo do nome também usa um `NSTextView` enquanto é editado.
            app.window.heldSheets.first?.makeFirstResponder(nil)
            let editor = try #require(HeadlessApp.view(NSTextView.self, in: sheet))
            editor.insertText("Revise as mudanças.", replacementRange: editor.selectedRange())
            try await app.press("Salvar")
            try await app.wait("linha do comando") { app.button("Editar o comando /codereview") }
            try await app.waitUntil("folha fechada") { app.window.heldSheets.isEmpty }
            #expect(app.text(containing: "Revise as mudanças.") != nil)
            #expect(app.model.preferences.customCommands.map(\.name) == ["codereview"])
        }
    }

    @Test("uma conversa que muda não refaz o formulário aberto")
    func sessionsDoNotRefreshTheSheet() async throws {
        try await HeadlessApp.run { app in
            defer { BodyCounter.counts = nil }
            try await app.connect("Agente simulado")
            let id = try #require(app.model.sessions.selectedSessionID)
            try await app.press("Configurações")
            try await app.press("Comandos")
            try await app.press("Novo comando")
            try await app.wait("folha") { app.button("Salvar") }
            let sheet = try #require(app.window.heldSheets.first?.contentView)
            sheet.layoutSubtreeIfNeeded()
            BodyCounter.counts = [:]
            for n in 0..<5 {
                app.model.sessions.updateDraft(id, "texto \(n)")
                app.model.sessions.appendSystemMessage(id, .verbatim("aviso \(n)"))
                try await Task.sleep(for: .milliseconds(20))
                sheet.layoutSubtreeIfNeeded()
            }
            #expect(BodyCounter.counts?["CustomCommandSheet"] == nil)
            // A contagem funciona: editar o próprio formulário o refaz.
            try await app.fill("command-name", "clear")
            try await app.wait("erro no campo") { app.text(containing: "/clear é um comando do app") }
            #expect((BodyCounter.counts?["CustomCommandSheet"] ?? 0) > 0)
        }
    }

    @Test("cada etapa ganha uma linha própria, sem as ações de uma mensagem da pessoa")
    func stepsAreRows() async throws {
        try await HeadlessApp.run { app in
            try await app.connect("Agente simulado")
            let summary = CustomCommand(name: "resumir", prompt: "Resuma.")
            app.model.saveCommand(summary)
            app.model.saveCommand(CustomCommand(name: "codereview", prompt: "Revise.", before: [CommandStep(.app("context"))], after: [CommandStep(.custom(summary.id))]))
            app.model.connectors.navigate(to: .agents)
            let id = try #require(app.model.sessions.selectedSessionID)
            app.model.sessions.updateDraft(id, "/codereview foque na autenticação")
            app.model.send()
            try await app.waitUntil("sequência concluída") { app.model.sessions.session(id)?.status == .completed }
            try await app.wait("última etapa") { app.text(containing: "Etapa 3 de 3 · Depois") }
            #expect(app.text(containing: "Etapa 1 de 3 · Antes") != nil)
            #expect(app.text(containing: "Etapa 2 de 3 · Principal") != nil)
            #expect(app.elements.count { $0.label == "Ações da mensagem de Você" } <= 1)
        }
    }
}
