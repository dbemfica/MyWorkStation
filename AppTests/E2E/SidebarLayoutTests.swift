import AppKit
import Domain
import Testing

extension AppFlowTests {
    @Test("card de sessão mostra o ícone do conector e mantém apenas o projeto no cabeçalho")
    func sessionCardHeaderUsesConnectorIcon() async throws {
        try await HeadlessApp.run { app in
            let selection = AgentSelection(providerID: ConnectorID("github-copilot"), modelID: "sintetico")
            let session = AgentSession(title: "Tarefa", project: "Projeto Exemplo", selection: selection)
            app.model.sessions.restore(sessions: [session], selected: session.id, favorites: [], projects: [])

            try await app.press("Agentes")
            try await app.wait("projeto no cabeçalho do card") {
                app.text(containing: "Projeto Exemplo")
            }

            #expect(app.first { $0.label == "GitHub Copilot · Projeto Exemplo" } == nil)
        }
    }

    /// A faixa da barra de título (28 pt) fica acima; o título deve encostar logo abaixo dela, sem o bloco vazio
    /// de antes. Só a tela montada mostra a posição final.
    @Test("título da sidebar encosta logo abaixo da barra de título")
    func sidebarTitleSitsAtTheTop() async throws {
        try await HeadlessApp.run { app in
            try await app.press("Agentes")
            let title = try await app.wait("título My Workstation") { app.first { $0.label == "My Workstation" } }
            // Coordenadas de tela crescem para cima: a distância do topo da janela até o topo do título é `maxY`.
            #expect(app.window.frame.maxY - title.frame.maxY < 50)
        }
    }

    /// A ordem das seções é testada no pacote; que a sessão em andamento encosta na base da sidebar, mesmo com
    /// poucas sessões, só se sabe depois do layout.
    @Test("sessão de projeto em andamento fica na base da sidebar")
    func runningSessionStaysAtTheSidebarBottom() async throws {
        try await HeadlessApp.run { app in
            let selection = AgentSelection(providerID: ConnectorID("simulated-agent"), modelID: "sintetico")
            let project = LocalProject(directory: URL(fileURLWithPath: "/tmp/Exemplo"))
            @MainActor func show(_ status: SessionStatus) {
                let sessions = [
                    AgentSession(title: "Tarefa", project: "Exemplo", selection: selection, status: status, projectID: project.id),
                    AgentSession(title: "Parada", project: "Exemplo", selection: selection, projectID: project.id),
                ]
                app.model.sessions.restore(sessions: sessions, selected: sessions[1].id, favorites: [], projects: [project])
            }
            @MainActor func distanceToBottom() -> CGFloat? {
                app.first { $0.isButton && $0.label.hasPrefix("Tarefa, ") }.map { $0.frame.minY - app.window.frame.minY }
            }

            show(.running)
            try await app.press("Agentes")
            try await app.waitUntil("tarefa em andamento na base", timeout: .seconds(5)) { distanceToBottom().map { $0 < 40 } ?? false }
            show(.awaitingAction)
            try await app.waitUntil("tarefa aguardando ação no alto", timeout: .seconds(5)) { distanceToBottom().map { $0 > 400 } ?? false }
        }
    }

    /// Só a tela montada prova que o botão abre a folha e que cada linha dela cria a sessão no lugar certo.
    @Test("nova sessão pergunta o projeto: cancelar não cria, e cada opção cria no seu lugar")
    func newSessionAsksForTheProject() async throws {
        try await HeadlessApp.run { app in
            let sessions = app.model.sessions
            let project = sessions.createProject(directory: URL(fileURLWithPath: "/sintetico/portal"), name: "Portal")
            let before = sessions.sessionIDs.count
            @MainActor func option(_ name: String) -> Element? { app.first { $0.isButton && $0.label.hasPrefix(name + ",") } }
            try await app.press("Agentes")

            try await app.press("Nova sessão")
            try await app.wait("projeto na folha") { option("Portal") }
            app.expectInvisible()
            try await app.press("Cancelar")
            try await app.waitUntil("folha fechada") { app.button("Cancelar") == nil }
            #expect(sessions.sessionIDs.count == before)

            for (name, id) in [("Portal", ProjectID?.some(project.id)), ("Sem projeto", nil)] {
                try await app.press("Nova sessão")
                let row = try await app.wait("opção \(name)") { option(name) }
                #expect(row.press())
                try await app.waitUntil("folha fechada") { app.button("Cancelar") == nil }
                #expect(sessions.selectedInfo?.projectID == id)
            }
            #expect(sessions.sessionIDs.count == before + 2)
        }
    }

    /// A ligação entre os campos e o botão está na view. O seletor de pasta do sistema fica de fora: abriria uma janela.
    @Test("novo projeto abre o formulário, e só o nome não basta para criar")
    func newProjectNeedsAFolder() async throws {
        try await HeadlessApp.run { app in
            try await app.press("Agentes")
            try await app.press("Novo projeto")
            try await app.wait("escolha da pasta") { app.button("Escolher pasta do projeto") }
            // O identificador vale para o rótulo e para o campo; só o campo aceita texto.
            let field = try await app.wait("campo do nome") {
                app.elements.lazy.filter { $0.identifier == "project-name" }
                    .compactMap { ($0.object as? NSCell)?.controlView as? NSTextField ?? $0.object as? NSTextField }.first
            }
            #expect(field.window?.makeFirstResponder(field) == true)
            let editor = try #require(field.currentEditor() as? NSTextView)
            editor.insertText("Portal", replacementRange: NSRange(location: 0, length: 0))
            try await app.waitUntil("nome escrito") { field.stringValue == "Portal" }
            #expect(app.button("Criar projeto")?.isEnabled == false)
            try await app.press("Cancelar")
            try await app.waitUntil("folha fechada") { app.button("Criar projeto") == nil }
            #expect(app.model.sessions.projects.isEmpty)
        }
    }
}
