import AppKit
@testable import Application
import Domain
import Testing

extension AppFlowTests {
    /// Só a tela montada liga o rascunho ao botão, à tecla Enter e ao cartão na conversa.
    @Test("! troca o botão para Executar e Enter mostra a saída na conversa, sem chamar o agente")
    func bangRunsInTheTerminal() async throws {
        try await HeadlessApp.run { app in
            try await app.press("Agentes")
            let id = try #require(app.model.sessions.selectedSessionID)
            try await app.type("!")
            try await app.waitUntil("modo terminal") { app.element(id: "composer-shell-badge") != nil }
            #expect(app.button("Executar")?.isEnabled == false)
            #expect(app.button("Enviar") == nil)
            try await app.type("ls $HOME")
            try await app.waitUntil("comando pronto") { app.button("Executar")?.isEnabled == true }
            #expect(app.element(id: "composer-menu") == nil)
            try await app.key(.enter)
            try await app.waitUntil("saída na conversa") { app.text(containing: "saída simulada de ls $HOME") != nil }
            try await app.waitUntil("compositor de volta") { app.button("Enviar") != nil && app.composer?.string == "" }
            #expect(app.model.sessions.session(id)?.messages.isEmpty == true)

            try await app.press("Anexar à mensagem")
            #expect(app.model.sessions.session(id)?.context.map(\.title) == ["Comando: ls $HOME"])
        }
    }

    /// O botão existe só no cartão montado e age sobre o processo em andamento.
    @Test("Interromper encerra o comando em andamento")
    func stopsTheCommand() async throws {
        try await HeadlessApp.run { app in
            try await app.press("Agentes")
            let id = try #require(app.model.sessions.selectedSessionID)
            try await app.type("!espera")
            try await app.key(.enter)
            try await app.press("Interromper comando")
            try await app.waitUntil("comando interrompido") { app.model.sessions.session(id)?.activities.first?.state == .declined }
        }
    }

    /// A lista depende do editor, do menu e do foco ligados na mesma tela.
    @Test("@ lista os arquivos do projeto e Enter insere o caminho")
    func atListsFiles() async throws {
        try await HeadlessApp.run { app in
            try await app.press("Agentes")
            let sessions = app.model.sessions
            let id = try #require(sessions.selectedSessionID)
            sessions.mutate(id) { $0.workingDirectory = "/projeto-sintetico" }
            try await app.type("veja @outro")
            try await app.waitUntil("arquivo na lista") { app.text(containing: "Outro exemplo.swift") != nil }
            try await app.key(.enter)
            try await app.waitUntil("caminho inserido") { app.composer?.string == "veja @\"Fontes/Outro exemplo.swift\" " }
            #expect(sessions.session(id)?.messages.isEmpty == true)
        }
    }

    /// O texto, o contexto e o menu que continua aberto dependem do editor e da lista ligados na mesma tela.
    @Test("# lista o que está aberto, Ver mais inclui os fechados e Enter cita o item")
    func hashCitesGitHubItems() async throws {
        try await HeadlessApp.run { app in
            try await app.connect("GitHub")
            try await app.press("Agentes")
            let sessions = app.model.sessions
            let id = try #require(sessions.selectedSessionID)
            sessions.mutate(id) { $0.workingDirectory = "/projeto-sintetico" }
            try await app.type("veja #")
            try await app.waitUntil("PR aberto") { app.text(containing: "#42 Evitar refresh duplicado") != nil }
            #expect(app.text(containing: "#100 Cache no CI") == nil)
            try await app.type("issue/100")
            try await app.waitUntil("só Ver mais") { app.elements.filter { $0.identifier == "composer-menu-item" }.map(\.label) == ["Ver mais, Incluir fechadas"] }
            try await app.key(.enter)
            try await app.waitUntil("issue fechada") { app.text(containing: "#100 Cache no CI") != nil }
            #expect(app.composer?.string == "veja #issue/100")
            try await app.key(.enter)
            try await app.waitUntil("citação inserida") { app.composer?.string == "veja #100 " }
            #expect(sessions.session(id)?.context.map(\.title) == ["#100 Cache no CI"])
            #expect(sessions.session(id)?.messages.isEmpty == true)
            try await app.waitUntil("menu fechado") { app.element(id: "composer-menu") == nil }
        }
    }

    /// O texto, o contexto e o menu que continua aberto dependem do editor e da lista ligados na mesma tela.
    @Test("# junta GitHub e Azure DevOps, Ver mais inclui o card fechado e Enter o cita")
    func hashCitesAzureCards() async throws {
        try await HeadlessApp.run(simulatedAzure: true) { app in
            try await app.connect("GitHub")
            await app.model.applyConnectorConfiguration(AppModel.azureID, ["organization": "https://dev.azure.com/exemplo", "pat": "pat-ficticio"])
            await app.model.connectors.run(.connect, on: AppModel.azureID)
            try await app.press("Agentes")
            let sessions = app.model.sessions
            let id = try #require(sessions.selectedSessionID)
            sessions.mutate(id) { $0.workingDirectory = "/projeto-sintetico" }
            try await app.type("veja #")
            try await app.waitUntil("PR do GitHub") { app.text(containing: "#42 Evitar refresh duplicado") != nil }
            try await app.waitUntil("card e PR do Azure") {
                app.text(containing: "#1 Corrigir carrinho") != nil && app.text(containing: "#31 Ajustar vitrine") != nil
            }
            #expect(app.text(containing: "#3 Remover banner antigo") == nil)
            try await app.type("card/3")
            try await app.waitUntil("só Ver mais") { app.elements.filter { $0.identifier == "composer-menu-item" }.map(\.label) == ["Ver mais, Incluir fechadas"] }
            try await app.key(.enter)
            try await app.waitUntil("card fechado") {
                app.elements.contains { $0.label == "#3 Remover banner antigo, Task · Closed · Loja · Azure DevOps" }
            }
            try await app.key(.enter)
            try await app.waitUntil("citação inserida") { app.composer?.string == "veja AB#3 " }
            #expect(sessions.session(id)?.context.map(\.kind) == [.workItem])
            #expect(sessions.session(id)?.messages.isEmpty == true)
        }
    }

    /// Conta as telas refeitas: só a árvore montada mostra que a saída fica no cartão.
    @Test("a saída de um comando do usuário refaz só o próprio cartão")
    func commandOutputRefreshesOnlyItsCard() async throws {
        try await HeadlessApp.run { app in
            defer { BodyCounter.counts = nil }
            try await app.press("Agentes")
            let sessions = app.model.sessions
            let id = try #require(sessions.selectedSessionID)
            for name in ["um", "dois"] {
                var item = ActivityItem(id: name, kind: .command, title: name, output: "início")
                item.startedByUser = true
                sessions.mutate(id) { $0.startActivity(item) }
            }
            try await app.waitUntil("cartões") { app.elements.filter { $0.identifier == "user-command" }.count == 2 }
            try await Task.sleep(for: .milliseconds(100))
            app.window.contentView?.layoutSubtreeIfNeeded()
            BodyCounter.counts = [:]
            for i in 0..<10 {
                sessions.mutate(id, .stream(message: nil, activities: ["um"])) { $0.setOutput("início \(i)", cut: false, of: "um") }
                app.window.contentView?.layoutSubtreeIfNeeded()
            }
            let counts = BodyCounter.counts ?? [:]
            #expect((1...10).contains(counts["UserCommandCard"] ?? 0))
            #expect(counts.filter { $0.key != "UserCommandCard" && $0.key != "ThreadView" } == [:])
        }
    }
}
