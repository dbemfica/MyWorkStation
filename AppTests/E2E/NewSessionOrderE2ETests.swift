import AppKit
import Testing
import Domain
import Application

/// A regra da ordem é testada no pacote. Aqui se confere o que só a folha montada mostra: "Sem projeto" em primeiro
/// e os projetos na ordem de uso, com a bolinha da cor antes da pasta. Com `TEST_RUNNER_MW_PRINTS`, também grava a imagem para revisão visual.
@MainActor
@Suite("Ordem dos projetos na nova sessão", .serialized)
struct NewSessionOrderE2ETests {
    @Test("Sem projeto vem primeiro e, depois, o projeto usado por último")
    func mostRecentProjectComesSecond() async throws {
        try await HeadlessApp.run { app in
            let sessions = app.model.sessions
            let names = ["Portal", "Loja", "Site", "Agenda"]
            let projects = names.map { sessions.createProject(directory: URL(fileURLWithPath: "/sintetico/\($0.lowercased())"), name: $0) }
            for index in [3, 0, 2, 1] { _ = try #require(sessions.createSession(in: projects[index].id)) }
            app.model.requestNewSession()
            try await app.waitUntil("folha de nova sessão") { !app.window.heldSheets.isEmpty && app.text(containing: "Sessão sem pasta") != nil }
            let sheet = try #require(app.window.heldSheets.first?.contentView)
            let expected = ["Sem projeto", "Loja", "Site", "Portal", "Agenda"]
            let rows = Element(sheet).subtree.filter(\.isButton).compactMap { row in expected.first { row.label.hasPrefix($0) } }
            #expect(rows == expected)
            if let folder = ProcessInfo.processInfo.environment["MW_PRINTS"] {
                for _ in 0..<10 { try await Task.sleep(for: .milliseconds(30)); sheet.layoutSubtreeIfNeeded() }
                try app.snapshot().write(to: URL(fileURLWithPath: folder).appendingPathComponent("nova-sessao.png"))
            }
        }
    }
    @Test("a bolinha da cor fica à esquerda da pasta, só na linha do projeto com essa cor")
    func colorDotComesBeforeTheFolder() async throws {
        try await HeadlessApp.run { app in
            for (name, color) in [("Portal", ProjectColor.red), ("Loja", .blue)] {
                app.model.sessions.createProject(directory: URL(fileURLWithPath: "/sintetico/\(name.lowercased())"), name: name, color: color)
            }
            app.model.requestNewSession()
            try await app.waitUntil("folha de nova sessão") { !app.window.heldSheets.isEmpty && app.text(containing: "Sessão sem pasta") != nil }
            let window = try #require(app.window.heldSheets.first), sheet = try #require(window.contentView)
            sheet.layoutSubtreeIfNeeded()
            let image = try #require(sheet.bitmapImageRepForCachingDisplay(in: sheet.bounds))
            sheet.cacheDisplay(in: sheet.bounds, to: image)
            let scale = CGFloat(image.pixelsWide) / sheet.bounds.width
            // A folha tem barra de título: a altura é medida pela view, não pela janela.
            /// Distância da borda esquerda da linha até cada ponto que atende à condição.
            @MainActor func points(_ row: String, _ matches: (NSColor) -> Bool) throws -> [CGFloat] {
                let frame = try #require(Element(sheet).subtree.first { $0.isButton && $0.label.hasPrefix(row) }).frame
                let left = Int((frame.minX - window.frame.minX) * scale), top = Int((sheet.bounds.height - (frame.maxY - window.frame.minY)) * scale)
                var found: [CGFloat] = []
                for x in 0..<Int(frame.width * scale) {
                    for y in 0..<Int(frame.height * scale) {
                        if let color = image.colorAt(x: left + x, y: top + y), matches(color) { found.append(CGFloat(x) / scale) }
                    }
                }
                return found
            }
            @MainActor func isRed(_ c: NSColor) -> Bool { c.redComponent > 0.7 && c.greenComponent < 0.55 && c.blueComponent < 0.55 }
            /// Ícone e textos são cinza-claros.
            @MainActor func isInk(_ c: NSColor) -> Bool { min(c.redComponent, c.greenComponent, c.blueComponent) > 0.5 }
            let dot = try points("Portal", isRed)
            #expect(dot.count > 20, "a bolinha está na linha")
            #expect((dot.max() ?? 99) < (try points("Portal", isInk).min() ?? 0), "e vem antes da pasta")
            #expect(try points("Loja", isRed).isEmpty)
            #expect(try points("Sem projeto", isRed).isEmpty)
            // Sem bolinha, o ícone continua alinhado com os demais.
            let icons = try ["Sem projeto", "Portal", "Loja"].map { try #require(points($0, isInk).min()) }
            #expect((icons.max() ?? 99) - (icons.min() ?? 0) < 3)
        }
    }
}
