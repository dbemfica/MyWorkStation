import AppKit
import Testing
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
}
