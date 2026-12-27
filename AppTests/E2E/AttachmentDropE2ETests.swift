import AppKit
import Domain
import Testing

/// Precisam da tela montada: conferem onde a área fica, a ligação com o modelo e quais telas o arraste refaz.
extension AppFlowTests {
    private func dropArea(_ app: HeadlessApp) -> AttachmentDropView? {
        app.window.contentView.flatMap { HeadlessApp.view(AttachmentDropView.self, in: $0) }
    }

    @Test("a área de soltar cobre só a conversa e some nas outras telas")
    func dropAreaCoversOnlyTheConversation() async throws {
        try await HeadlessApp.run { app in
            try await app.press("Agentes")
            let id = try #require(app.model.sessions.selectedSessionID)
            app.model.panels.open(.linkedItems, in: id)
            let area = try await app.wait("área de soltar") { dropArea(app) }
            try await app.waitUntil("painel lateral aberto") {
                app.window.contentView?.layoutSubtreeIfNeeded()
                return area.convert(area.bounds, to: nil).maxX < app.window.frame.width - 100
            }
            let frame = area.convert(area.bounds, to: nil)
            let sidebar = Size.railWidth + app.model.preferences.sidebarWidth
            #expect(abs(frame.minX - sidebar - 1) <= 1, "começa depois da sidebar")
            let composer = try #require(app.composer)
            #expect(frame.contains(composer.convert(composer.visibleRect, to: nil)), "o campo de texto fica dentro")
            let types = Set(composer.registeredDraggedTypes.map(\.rawValue))
            #expect(!types.isDisjoint(with: ["public.utf8-plain-text", "NSStringPboardType"]), "texto arrastado continua indo para o campo")
            #expect(types.isDisjoint(with: ["public.file-url", "NSFilenamesPboardType"]), "arquivo sobre o campo é da conversa")
            #expect(frame.height > app.window.frame.height - 40, "vai do alto ao pé da conversa")

            try await app.press("Dashboard")
            try await app.waitUntil("sem área no Dashboard") { dropArea(app) == nil }
            try await app.press("Agentes")
            try await app.waitUntil("área de volta") { dropArea(app) != nil }
            app.model.sessions.restore(sessions: [], selected: nil, favorites: [])
            try await app.waitUntil("sem área sem sessão") { dropArea(app) == nil }
        }
    }

    @Test("soltar documentos, planilhas, vídeos e imagem anexa todos, com aviso só durante o arraste")
    func droppingAttachesEveryKind() async throws {
        let names = ["foto.png", "relatorio.pdf", "contrato.docx", "planilha.xlsx", "dados.csv", "video.mp4", "gravacao.mov"]
        let (folder, files) = try DroppedSamples.write(names)
        defer { try? FileManager.default.removeItem(at: folder) }
        try await HeadlessApp.run { app in
            try await app.connect("Agente simulado")
            try await app.press("Agentes")
            let id = try #require(app.model.sessions.selectedSessionID)
            let area = try await app.wait("área de soltar") { dropArea(app) }
            let drag = FakeDrag(files: files)
            defer { drag.release() }
            #expect(app.element(id: "attachment-drop-overlay") == nil)
            #expect(area.draggingEntered(drag) == .copy)
            try await app.waitUntil("aviso visível") { app.element(id: "attachment-drop-overlay")?.label == "Solte para anexar, 7 arquivos" }
            #expect(area.performDragOperation(drag))
            try await app.waitUntil("aviso sumiu") { app.element(id: "attachment-drop-overlay") == nil }
            let session = try #require(app.model.sessions.session(id))
            #expect(session.draftAttachments.map(\.name) == ["foto.png"])
            #expect(session.context.map(\.title) == Array(names.dropFirst()))
        }
    }

    @Test("arrastar sobre a conversa não refaz mensagens nem compositor")
    func hoveringRefreshesNothingElse() async throws {
        try await HeadlessApp.run { app in
            defer { BodyCounter.counts = nil }
            try await app.press("Agentes")
            let area = try await app.wait("área de soltar") { dropArea(app) }
            let drag = FakeDrag(files: [URL(fileURLWithPath: "/exemplo/video.mp4")])
            defer { drag.release() }
            app.window.contentView?.layoutSubtreeIfNeeded()
            BodyCounter.counts = [:]
            for _ in 0..<5 {
                _ = area.draggingEntered(drag)
                try await app.waitUntil("aviso visível") { app.element(id: "attachment-drop-overlay") != nil }
                area.draggingExited(drag)
                try await app.waitUntil("aviso sumiu") { app.element(id: "attachment-drop-overlay") == nil }
            }
            #expect(BodyCounter.counts == [:])
        }
    }
}
