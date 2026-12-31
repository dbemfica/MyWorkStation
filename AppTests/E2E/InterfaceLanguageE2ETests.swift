import AppKit
import Foundation
import Testing
import Domain
import Application
import TestSupport

/// Só a tela montada mostra o seletor ligado ao modelo, o idioma dentro de folhas e alertas, que o SwiftUI
/// redefine, e se foco, rascunho e conversa resistem à troca.
@MainActor
@Suite("E2E: idioma da interface", .serialized)
struct InterfaceLanguageE2ETests {
    @Test("o seletor mostra a escolha, o idioma em uso só em Automático, e a página acompanha a troca")
    func picker() async throws {
        try await HeadlessApp.run { app in
            app.model.settingsSection = .application
            try await app.press("Configurações")
            try await app.wait("idioma em uso") { app.text(containing: "Em uso: Português (Brasil)") }
            try await app.wait("subtítulo") { app.text(containing: "Idioma, versão instalada e atualizações.") }
            let picker = try await app.wait("seletor") { app.first { $0.role == .popUpButton && $0.label.hasPrefix("Idioma da interface") } }
            #expect(picker.value == "Automático (idioma do sistema)")

            app.model.setInterfaceLanguage(.english)
            try await app.wait("página em inglês") { app.text(containing: "Language, installed version, and updates.") }
            let changed = try await app.wait("seletor em inglês") { app.first { $0.role == .popUpButton && $0.label.hasPrefix("Interface language") } }
            #expect(changed.value == "English (United States)")
            #expect(app.text(containing: "In use:") == nil)
            #expect(app.model.settingsSection == .application)
            #expect(app.button("Settings") != nil)
            #expect(app.button("Configurações") == nil)

            app.model.setInterfaceLanguage(.system)
            try await app.wait("volta ao sistema") { app.text(containing: "Em uso: Português (Brasil)") }
        }
    }

    @Test("folhas e alertas abrem no idioma escolhido", arguments: [InterfaceLanguage.english, .portuguese])
    func sheetsAndAlerts(language: InterfaceLanguage) async throws {
        let isEnglish = language == .english
        try await HeadlessApp.run(language: language) { app in
            try await app.press(isEnglish ? "Agents" : "Agentes")
            try await app.press(isEnglish ? "New project" : "Novo projeto")
            try await app.press(isEnglish ? "Cancel" : "Cancelar")
            try await app.waitUntil("folha fechada") { app.window.heldSheets.isEmpty }

            app.model.sessionToDelete = try #require(app.model.sessions.selectedInfo)
            let question = isEnglish ? "Delete session?" : "Excluir sessão?"
            try await app.wait("alerta") { app.text(containing: question) }
            #expect(app.button(isEnglish ? "Delete" : "Excluir") != nil)
            #expect(app.button(isEnglish ? "Cancel" : "Cancelar") != nil)
            app.model.sessionToDelete = nil
        }
    }

    @Test("o texto na tela muda quando só a tradução muda")
    func sameSourceWithAnotherTranslation() async throws {
        try await HeadlessApp.run(language: .english) { app in
            try await app.press("Agents")
            let id = app.model.sessions.createSession(project: "Portal")
            app.model.openSession(id)
            try await app.wait("título padrão") { app.first { !$0.isButton && ($0.label == "New session" || $0.value == "New session") } }
            app.model.sessions.rename(id, title: "Nova sessão")
            try await app.wait("título digitado") { app.first { !$0.isButton && ($0.label == "Nova sessão" || $0.value == "Nova sessão") } }
        }
    }

    @Test("trocar durante uma resposta preserva o turno, o rascunho, a seleção do texto e o foco")
    func switchingDuringAResponse() async throws {
        let agent = FakeAccountAgent(id: "claude-code", displayName: "Claude Code")
        agent.runtime.models = [ModelDescriptor(id: "m", providerID: agent.providerID, displayName: "Modelo", vendor: "V", efforts: [],
                                                defaultEffort: nil, speeds: [], isDefault: true)]
        agent.signIn("pessoa@exemplo.test")
        try await HeadlessApp.run(agents: [agent]) { app in
            await app.model.connectors.run(.connect, on: agent.providerID)
            await app.model.reloadCatalog()
            try await app.press("Agentes")
            try await app.type("tarefa sintética")
            try await app.key(.enter)
            try await app.waitUntil("turno iniciado") { agent.runtime.requests.count == 1 }
            try await app.wait("Interromper") { app.button("Interromper") }
            let id = try #require(app.model.sessions.selectedSessionID)
            let run = app.model.sessions.session(id)?.activeRunID
            try await app.type("rascunho em português")
            let composer = try #require(app.composer)
            composer.setSelectedRange(NSRange(location: 3, length: 4))
            app.window.makeFirstResponder(composer)

            app.model.setInterfaceLanguage(.english)
            try await app.wait("botão em inglês") { app.button("Interrupt") }
            #expect(app.button("Interromper") == nil)
            #expect(app.composer === composer, "o editor não pode ser recriado")
            #expect(app.window.firstResponder === composer)
            #expect(composer.string == "rascunho em português")
            #expect(composer.selectedRange() == NSRange(location: 3, length: 4))
            #expect(composer.accessibilityLabel() == "Message to the agent")
            #expect(app.text(containing: "tarefa sintética") != nil)
            #expect(app.model.sessions.session(id)?.activeRunID == run)
            #expect(agent.runtime.requests.count == 1)
            #expect(agent.runtime.cancelled.isEmpty)
            agent.runtime.emit(.completed)
            await app.model.sessions.waitUntilIdle(id)
        }
    }
}
