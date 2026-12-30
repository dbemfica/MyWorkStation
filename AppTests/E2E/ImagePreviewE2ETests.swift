import AppKit
import Testing
import Adapters
import Domain
import Application

/// A ligação do botão da conversa com a modal, e o tamanho da imagem nela, só existem na tela montada.
@MainActor
@Suite("Ampliar imagem na conversa", .serialized)
struct ImagePreviewE2ETests {
    private static func png(side: Int) throws -> Data {
        let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                                   bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSColor.systemTeal.setFill()
        NSRect(x: 0, y: 0, width: side, height: side).fill()
        NSGraphicsContext.restoreGraphicsState()
        return try #require(bitmap.representation(using: .png, properties: [:]))
    }

    @Test("a imagem do cartão de arquivo e a gerada na conversa abrem maiores e fecham")
    func opensAndCloses() async throws {
        let png = try Self.png(side: 1024)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("caneta-\(UUID().uuidString).png")
        try png.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        try await HeadlessApp.run { app in
            let selection = AgentSelection(providerID: ConnectorID("simulated-agent"), modelID: "sintetico")
            let run = RunID("turno-imagem")
            var session = AgentSession(title: "Imagem sintética", project: "Exemplo", selection: selection, status: .completed)
            var prompt = Message(role: .user, text: "Gere uma caneta", runID: run)
            prompt.turnTiming = TurnTiming(startedAt: Date(timeIntervalSinceNow: -60))
            prompt.turnTiming?.finish(.completed, at: Date())
            session.messages = [prompt, Message(role: .agent, text: "A imagem está em `\(url.path)`.", selection: selection, runID: run)]
            var image = ActivityItem(id: "imagem", runID: run, kind: .imageGeneration, title: "Gerador de imagens",
                                     input: "Caneta azul", state: .completed)
            image.previewImage = png
            session.activities = [image]
            app.model.sessions.restore(sessions: [session], selected: session.id, favorites: [])
            try await app.press("Agentes")

            for (button, title) in [("Abrir imagem \(url.lastPathComponent)", url.lastPathComponent),
                                    ("Abrir imagem: Caneta azul", "Caneta azul")] {
                try await app.press(button)
                let shown = try await app.wait("\(title) ampliada") {
                    app.first { $0.label == "Imagem ampliada: \(title)" && !$0.frame.isEmpty }
                }
                #expect(shown.frame.width > 480)
                #expect(abs(shown.frame.width - shown.frame.height) < 1)
                if let folder = ProcessInfo.processInfo.environment["IMAGE_PREVIEW_PRINT"] {
                    try app.snapshot().write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(title.hasPrefix("Caneta") ? "gerada" : "cartao").png"))
                }
                try await app.press("Fechar")
                try await app.waitUntil("modal fechada") { app.window.heldSheets.isEmpty && app.model.imagePreview == nil }
            }
        }
    }

    @Test("link Markdown de imagem local na resposta ganha URL file:// e abre a modal interna")
    func opensMarkdownImageLinkInPreview() async throws {
        let png = try Self.png(side: 640)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("print-\(UUID().uuidString).png").resolvingSymlinksInPath()
        try png.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        try await HeadlessApp.run { app in
            app.model.generatedFiles = GeneratedFilesStore(locator: GeneratedFileLocator())
            let selection = AgentSelection(providerID: ConnectorID("simulated-agent"), modelID: "sintetico")
            let run = RunID("turno-link")
            var session = AgentSession(title: "Link sintético", project: "Exemplo", selection: selection, status: .completed)
            var prompt = Message(role: .user, text: "Mostre o print", runID: run)
            prompt.turnTiming = TurnTiming(startedAt: Date(timeIntervalSinceNow: -60))
            prompt.turnTiming?.finish(.completed, at: Date())
            session.messages = [
                prompt,
                Message(role: .agent, text: "Prints:\n\n- [Janela ampla](\(url.path))", selection: selection, runID: run),
            ]
            app.model.sessions.restore(sessions: [session], selected: session.id, favorites: [])
            try await app.press("Agentes")

            let link = try await app.wait("link Janela ampla") {
                app.first { $0.role == .link && ($0.label == "Janela ampla" || $0.value == "Janela ampla") && !$0.frame.isEmpty }
            }
            let target = try #require(URL(string: link.identifier))
            #expect(target.scheme == "file")
            #expect(target.path == url.path)

            #expect(app.model.handleConversationLink(target, in: session.id))
            let shown = try await app.wait("\(url.lastPathComponent) ampliada") {
                app.first { $0.label == "Imagem ampliada: \(url.lastPathComponent)" && !$0.frame.isEmpty }
            }
            #expect(shown.frame.width > 480)
            try await app.press("Fechar")
            try await app.waitUntil("modal fechada") { app.window.heldSheets.isEmpty && app.model.imagePreview == nil }
        }
    }

    @Test("num turno que continua após orientação, os cartões de imagem ficam no fim do turno")
    func generatedFilesAppearAtEndOfContinuedTurn() async throws {
        let png = try Self.png(side: 320)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("final-\(UUID().uuidString).png").resolvingSymlinksInPath()
        try png.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        try await HeadlessApp.run { app in
            app.model.generatedFiles = GeneratedFilesStore(locator: GeneratedFileLocator())
            let selection = AgentSelection(providerID: ConnectorID("simulated-agent"), modelID: "sintetico")
            let run = RunID("turno-continuado")
            var session = AgentSession(title: "Continuado", project: "Exemplo", selection: selection, status: .completed)
            var prompt = Message(role: .user, text: "Gere o print", runID: run)
            prompt.turnTiming = TurnTiming(startedAt: Date(timeIntervalSinceNow: -60))
            prompt.turnTiming?.finish(.completed, at: Date())
            session.messages = [
                prompt,
                Message(role: .agent, text: "Vou preparar os arquivos.", selection: selection, runID: run),
                Message(role: .user, text: "Inclua a captura final", runID: run),
                Message(role: .agent, text: "Captura pronta em [Janela ampla](\(url.path)).", selection: selection, runID: run),
            ]
            app.model.sessions.restore(sessions: [session], selected: session.id, favorites: [])
            try await app.press("Agentes")

            let card = try await app.wait("cartão da imagem no fim do turno") {
                app.button("Abrir imagem \(url.lastPathComponent)")
            }
            let finalText = try await app.wait("mensagem final") { app.text(containing: "Captura pronta") }
            // Em coordenadas AppKit, Y cresce para cima: um cartão abaixo da mensagem final tem maxY menor que o minY dela.
            #expect(card.frame.maxY <= finalText.frame.minY + 4,
                    "o cartão (\(card.frame)) deveria ficar abaixo da mensagem final (\(finalText.frame))")
        }
    }

    /// O tamanho da imagem no cartão e a adaptação à largura só existem na tela montada.
    @Test("a imagem do arquivo gerado aparece grande na conversa, sem clicar, e mantém os comandos",
          arguments: [CGSize(width: 1280, height: 820), CGSize(width: 720, height: 820)])
    func generatedFileImageIsLarge(window: CGSize) async throws {
        let bitmap = try #require(NSBitmapImageRep(data: Self.png(side: 1600)))
        let wide = try #require(bitmap.cgImage?.cropping(to: CGRect(x: 0, y: 0, width: 1600, height: 1000)))
        let png = try #require(NSBitmapImageRep(cgImage: wide).representation(using: .png, properties: [:]))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("grande-\(UUID().uuidString).png").resolvingSymlinksInPath()
        try png.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        try await HeadlessApp.run(size: window) { app in
            app.model.generatedFiles = GeneratedFilesStore(locator: GeneratedFileLocator())
            let selection = AgentSelection(providerID: ConnectorID("simulated-agent"), modelID: "sintetico")
            let run = RunID("turno-grande")
            var session = AgentSession(title: "Imagem grande", project: "Exemplo", selection: selection, status: .completed)
            var prompt = Message(role: .user, text: "Gere o print", runID: run)
            prompt.turnTiming = TurnTiming(startedAt: Date(timeIntervalSinceNow: -60))
            prompt.turnTiming?.finish(.completed, at: Date())
            session.messages = [prompt, Message(role: .agent, text: "Captura em `\(url.path)`.", selection: selection, runID: run)]
            app.model.sessions.restore(sessions: [session], selected: session.id, favorites: [])
            if app.button("Agentes") != nil { try await app.press("Agentes") }

            let name = url.lastPathComponent
            let image = try await app.wait("imagem grande") { app.first { $0.label == "Imagem \(name)" && !$0.frame.isEmpty } }
            #expect(image.frame.width > (window.width > 1000 ? 600 : 260))
            #expect(image.frame.height <= 560.5)
            #expect(abs(image.frame.width / image.frame.height - 1.6) < 0.02)
            #expect(image.frame.minX >= app.window.frame.minX && image.frame.maxX <= app.window.frame.maxX)
            if let folder = ProcessInfo.processInfo.environment["IMAGE_PREVIEW_PRINT"] {
                try await Task.sleep(for: .seconds(1))
                try app.snapshot().write(to: URL(fileURLWithPath: folder).appendingPathComponent("conversa-\(Int(window.width)).png"))
            }
            try await app.press("Copiar arquivo \(name)")
            #expect(app.model.toast == "Arquivo copiado")
            try await app.press("Abrir imagem \(name)")
            #expect(app.model.imagePreview?.title == name)
        }
    }
}
