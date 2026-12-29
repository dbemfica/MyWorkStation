import AppKit
import Domain
import Testing

extension AppFlowTests {
    /// Qual versão da barra aparece, e se ela cabe, só se sabe com os textos medidos na tela.
    @Test("barra do compositor encurta com a largura e volta a crescer, sempre dentro do compositor")
    func composerToolbarFitsTheWidth() async throws {
        try await HeadlessApp.run(size: CGSize(width: 1280, height: 820)) { app in
            let selection = AgentSelection(providerID: ConnectorID("simulated-agent"), modelID: "sintetico", effort: "high")
            let session = AgentSession(title: "Largura", project: "Exemplo", selection: selection)
            app.model.sessions.restore(sessions: [session], selected: session.id, favorites: [])
            app.model.updatePreferences { $0.sidebarCollapsed = true }
            try await app.press("Agentes")

            @MainActor func frames() -> (container: NSRect, attachment: NSRect, send: NSRect, picker: NSRect)? {
                guard let container = app.element(id: "composer-container"),
                      let attachment = container.subtree.first(where: { @MainActor in $0.label == "Anexar arquivos ou imagens" }),
                      let send = container.subtree.first(where: { @MainActor in $0.isButton && ["Enviar", "Interromper"].contains($0.label) }),
                      let picker = container.subtree.first(where: { @MainActor in $0.label == "Selecionar agente e modelo" }) else { return nil }
                return (container.frame, attachment.frame, send.frame, picker.frame)
            }
            @MainActor func settled(_ width: CGFloat, _ what: String, _ ok: @escaping @MainActor ((container: NSRect, attachment: NSRect, send: NSRect, picker: NSRect)) -> Bool) async throws -> NSRect {
                app.window.setContentSize(NSSize(width: width, height: 820))
                return try await app.wait("\(what) em \(width)") {
                    guard let f = frames(), ok(f), f.send.maxX <= f.container.maxX, f.attachment.minX >= f.container.minX else { return nil }
                    return f.picker
                }
            }
            @MainActor func inline(_ f: (container: NSRect, attachment: NSRect, send: NSRect, picker: NSRect)) -> Bool { abs(f.attachment.midY - f.send.midY) <= 4 }

            let full = try await settled(1280, "versão completa", inline)
            let short = try await settled(640, "versão sem resumo") { inline($0) && $0.picker.width < full.width - 10 }
            #expect(short.width < full.width)
            // Turno em andamento (Interromper) e painel lateral aberto: nem a versão curta cabe numa linha.
            var running = session
            running.status = .running
            app.model.sessions.restore(sessions: [running], selected: session.id, favorites: [])
            app.model.toggleSidePanel()
            _ = try await settled(640, "versão em duas linhas") { !inline($0) }
            app.model.toggleSidePanel()
            app.model.sessions.restore(sessions: [session], selected: session.id, favorites: [])
            let again = try await settled(1280, "versão completa de novo") { inline($0) && abs($0.picker.width - full.width) < 1 }
            #expect(abs(again.width - full.width) < 1)
        }
    }
}
