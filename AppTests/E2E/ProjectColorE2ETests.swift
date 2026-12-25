import AppKit
import Domain
import Testing

/// Só a tela montada mostra a posição dos campos e da bolinha e a ligação entre a folha e o modelo.
extension AppFlowTests {
    /// O identificador vale para o rótulo e para o campo; só o campo aceita texto.
    private func nameField(in app: HeadlessApp) -> (element: Element, view: NSTextField)? {
        app.elements.lazy.filter { $0.identifier == "project-name" }.compactMap { element in
            (((element.object as? NSCell)?.controlView ?? element.object) as? NSTextField).map { (element, $0) }
        }.first
    }

    @Test("novo projeto traz nome, cor e pasta nessa ordem, com uma cor sugerida que pode ser trocada")
    func newProjectOffersColors() async throws {
        try await HeadlessApp.run { app in
            app.model.sessions.createProject(directory: URL(fileURLWithPath: "/sintetico/portal"), color: ProjectColor.allCases[0])
            try await app.press("Agentes")
            try await app.press("Novo projeto")
            let folder = try await app.wait("pasta") { app.button("Escolher pasta do projeto") }
            let swatches = ProjectColor.allCases.compactMap { app.button("Cor \($0.label)") }
            #expect(swatches.count == 16)
            let name = try #require(nameField(in: app)?.element)
            // Coordenadas de tela crescem para cima.
            for swatch in swatches {
                #expect(swatch.frame.maxY <= name.frame.minY)
                #expect(swatch.frame.minY >= folder.frame.maxY)
            }
            @MainActor func selected() -> [ProjectColor] {
                ProjectColor.allCases.filter { app.button("Cor \($0.label)")?.isSelected == true }
            }
            try await app.waitUntil("cor livre sugerida") { selected() == [ProjectColor.allCases[1]] }
            try await app.press("Cor \(ProjectColor.red.label)")
            try await app.waitUntil("cor trocada") { selected() == [.red] }
        }
    }

    @Test("a cor do projeto aparece à esquerda do nome no card, e a sessão sem projeto não tem cor")
    func sidebarShowsTheProjectColor() async throws {
        try await HeadlessApp.run { app in
            let selection = AgentSelection(providerID: ConnectorID("simulated-agent"), modelID: "sintetico")
            let project = LocalProject(directory: URL(fileURLWithPath: "/sintetico/portal"), color: .red)
            let sessions = [
                AgentSession(title: "Com cor", project: "portal", selection: selection, projectID: project.id),
                AgentSession(title: "Sem cor", project: "Sem projeto", selection: selection),
            ]
            app.model.sessions.restore(sessions: sessions, selected: sessions[1].id, favorites: [], projects: [project])
            try await app.press("Agentes")
            @MainActor func card(_ title: String) -> Element? { app.first { $0.isButton && $0.label.hasPrefix(title + ", ") } }
            try await app.wait("cards") { card("Sem cor") }
            /// Pontos vermelhos do card (a imagem não preserva o valor exato da cor), medidos a partir da borda esquerda.
            @MainActor func colored(_ title: String) throws -> [CGFloat] {
                let frame = try #require(card(title)).frame
                let image = try #require(NSBitmapImageRep(data: app.snapshot(scale: 1)))
                let left = Int(frame.minX - app.window.frame.minX), top = Int(app.window.frame.maxY - frame.maxY)
                var found: [CGFloat] = []
                for x in 0..<Int(frame.width) {
                    for y in 0..<Int(frame.height) {
                        guard let c = image.colorAt(x: left + x, y: top + y) else { continue }
                        if c.redComponent > 0.7, c.greenComponent < 0.55, c.blueComponent < 0.55 { found.append(CGFloat(x)) }
                    }
                }
                return found
            }
            let dot = try colored("Com cor")
            #expect(dot.count > 20, "a bolinha está no card")
            #expect((dot.max() ?? 99) < 24, "e fica na borda esquerda, antes do nome")
            #expect(try colored("Sem cor").isEmpty)
        }
    }

    @Test("Configurações → Projetos lista os projetos, e a edição chega à lista")
    func settingsEditProjects() async throws {
        try await HeadlessApp.run { app in
            try await app.press("Configurações")
            try await app.press("Projetos")
            try await app.wait("lista vazia") { app.text(containing: "Nenhum projeto") }
            let sessions = app.model.sessions
            sessions.createProject(directory: URL(fileURLWithPath: "/sintetico/portal"), name: "Portal", color: .blue)
            sessions.createProject(directory: URL(fileURLWithPath: "/sintetico/site"), name: "Site", color: .green)
            try await app.wait("segundo projeto") { app.button("Editar projeto Site") }
            #expect(app.text(containing: "/sintetico/portal") != nil)

            try await app.press("Editar projeto Portal")
            try await app.wait("folha") { app.button("Salvar") }
            #expect(app.button("Cor \(ProjectColor.blue.label)")?.isSelected == true)
            try await app.press("Cor \(ProjectColor.red.label)")
            let field = try #require(nameField(in: app)).view
            #expect(field.window?.makeFirstResponder(field) == true)
            let editor = try #require(field.currentEditor() as? NSTextView)
            editor.insertText("Portal novo", replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
            try await app.waitUntil("nome escrito") { field.stringValue == "Portal novo" }
            try await app.press("Salvar")
            try await app.waitUntil("folha fechada") { app.button("Salvar") == nil }
            try await app.wait("nome novo") { app.button("Editar projeto Portal novo") }
            #expect(sessions.projects.map(\.color) == [.red, .green])
            #expect(sessions.projects.map(\.workingDirectory) == ["/sintetico/portal", "/sintetico/site"])
        }
    }
}

extension Element {
    fileprivate var isSelected: Bool {
        let selector = #selector(NSAccessibilityProtocol.isAccessibilitySelected)
        guard object.responds(to: selector) else { return false }
        return unsafeBitCast(object, to: (any NSAccessibilityProtocol).self).isAccessibilitySelected()
    }
}
