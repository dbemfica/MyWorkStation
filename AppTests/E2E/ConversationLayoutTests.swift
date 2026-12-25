import AppKit
import Domain
import Testing

extension AppFlowTests {
    /// Só a árvore da tela montada confirma a posição relativa das duas autorias e seus rótulos.
    @Test("pergunta à direita e resposta de texto à esquerda em janela estreita")
    func conversationAlignsMessagesByAuthor() async throws {
        try await HeadlessApp.run(size: CGSize(width: 1024, height: 760)) { app in
            let selection = AgentSelection(providerID: ConnectorID("simulated-agent"), modelID: "sintetico")
            var session = AgentSession(title: "Conversa sintética", project: "Exemplo", selection: selection)
            let question = "Qual é o resultado?"
            let answer = "A verificação terminou.\n\nO resultado foi registrado."
            session.messages = [Message(role: .user, text: question), Message(role: .agent, text: answer, selection: selection)]
            app.model.sessions.restore(sessions: [session], selected: session.id, favorites: [])
            try await app.press("Agentes")

            let user = try await app.wait("mensagem do usuário") {
                app.text(containing: question).flatMap { $0.frame.isEmpty ? nil : $0 }
            }
            let agent = try await app.wait("mensagem do agente") {
                app.text(containing: "O resultado foi registrado.").flatMap { $0.frame.isEmpty ? nil : $0 }
            }
            #expect(user.frame.minX > agent.frame.minX)
            #expect(app.text(containing: "Você") != nil)
            #expect(app.text(containing: "Concluído") != nil)
            #expect(app.first { $0.isButton && $0.label.hasPrefix("Ações do agente") } == nil)
        }
    }

    /// Só a tela montada mostra que a imagem fica visível com o grupo de ações recolhido.
    @Test("imagem gerada aparece na conversa sem expandir as ações")
    func conversationShowsGeneratedImage() async throws {
        try await HeadlessApp.run { app in
            let selection = AgentSelection(providerID: ConnectorID("simulated-agent"), modelID: "sintetico")
            let run = RunID("turno-imagem")
            var session = AgentSession(title: "Imagem sintética", project: "Exemplo", selection: selection)
            session.messages = [Message(role: .user, text: "Gere uma caneta"),
                                Message(role: .agent, text: "Aqui está a caneta.", selection: selection, runID: run)]
            var image = ActivityItem(id: "imagem", runID: run, kind: .imageGeneration, title: "Gerador de imagens",
                                     input: "Uma caneta azul", state: .completed)
            image.previewImage = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aC1sAAAAASUVORK5CYII=")
            session.activities = [image]
            app.model.sessions.restore(sessions: [session], selected: session.id, favorites: [])
            try await app.press("Agentes")

            let shown = try await app.wait("imagem gerada") {
                app.first { $0.label == "Imagem gerada: Uma caneta azul" && !$0.frame.isEmpty }
            }
            #expect(shown.frame.width > 0)
            #expect(app.first { $0.isButton && $0.label.hasPrefix("Ações do agente") } != nil)
            #expect(app.first { $0.isButton && $0.label.hasPrefix("Geração de imagem") } == nil)
        }
    }

    /// A posição do botão junto da imagem e o cartão fora do grupo recolhido só existem na tela montada.
    @Test("cada imagem tem o seu botão de copiar, e o PDF aparece com as ações recolhidas")
    func generatedResultsHaveCopyButtons() async throws {
        try await HeadlessApp.run { app in
            let selection = AgentSelection(providerID: ConnectorID("simulated-agent"), modelID: "sintetico")
            let run = RunID("turno-arquivos")
            var session = AgentSession(title: "Arquivos sintéticos", project: "Exemplo", selection: selection, status: .completed)
            var prompt = Message(role: .user, text: "Gere três canetas e um relatório", runID: run)
            prompt.turnTiming = TurnTiming(startedAt: Date(timeIntervalSinceNow: -60))
            prompt.turnTiming?.finish(.completed, at: Date())
            session.messages = [prompt, Message(role: .agent, text: "O relatório está em `relatorio.pdf`.", selection: selection, runID: run)]
            session.activities = ["azul", "verde", "preta"].map { color in
                var image = ActivityItem(id: color, runID: run, kind: .imageGeneration, title: "Gerador de imagens",
                                         input: "Caneta \(color)", state: .completed)
                image.previewImage = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aC1sAAAAASUVORK5CYII=")
                return image
            }
            app.model.sessions.restore(sessions: [session], selected: session.id, favorites: [])
            try await app.press("Agentes")

            for color in ["azul", "verde", "preta"] {
                let button = try await app.wait("copiar \(color)") { app.button("Copiar imagem: Caneta \(color)") }
                let image = try #require(app.first { $0.label == "Imagem gerada: Caneta \(color)" })
                #expect(abs(button.frame.maxY - image.frame.maxY) < 40)
            }
            try await app.press("Copiar imagem: Caneta verde")
            #expect(app.model.toast == "Imagem copiada")
            try await app.press("Copiar arquivo relatorio.pdf")
            #expect(app.model.toast == "Arquivo copiado")
        }
    }
}
