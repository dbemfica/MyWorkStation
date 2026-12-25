import AppKit
@testable import Application
import Domain
import Testing

extension AppFlowTests {
    /// Só a tela montada tem a rolagem e a pilha preguiçosa: o unitário não mostra se o fim é seguido quando a
    /// resposta chega em blocos, nem se uma resposta sem bloco pronto ocupa espaço.
    @Test("a resposta em blocos é seguida até o fim, e quem lê mais acima não é movido")
    func followsBlocksFromTheEnd() async throws {
        try await HeadlessApp.run(size: CGSize(width: 760, height: 820)) { app in
            try await app.connect("Agente simulado")
            try await app.press("Agentes")
            var session = try #require(app.model.sessions.selectedSession)
            session.status = .running
            session.messages = (1...5).flatMap { number in
                [
                    Message(role: .user, text: "Pergunta simulada \(number)"),
                    Message(role: .agent, text: String(repeating: "Parágrafo de exemplo na resposta anterior.\n\n", count: 12)),
                ]
            }
            session.messages.append(Message(role: .agent, text: "", state: .streaming, selection: session.selection))
            app.model.sessions.revealPacing = RevealPacing(interval: .zero, idle: .seconds(60))
            app.model.sessions.restore(sessions: [session], selected: session.id, favorites: [])
            try await app.waitUntil("conversa no fim") { app.text(containing: "Pergunta simulada 5") != nil }
            let history = try #require(app.history)
            let answer = try #require(session.messages.last?.id)
            let timeline = try #require(app.model.sessions.projection(session.id)?.timeline)
            @MainActor func append(_ text: String) {
                app.model.sessions.mutate(session.id, .stream(message: answer, activities: [])) {
                    $0.messages[$0.messages.count - 1].text += text
                }
            }
            /// Distância até o fim do conteúdo.
            @MainActor func distance() -> CGFloat {
                (history.documentView?.frame.height ?? 0) - history.contentView.bounds.maxY
            }
            @MainActor func settle() async throws {
                var last = -CGFloat.infinity
                for _ in 0..<100 {
                    app.window.contentView?.layoutSubtreeIfNeeded()
                    try await Task.sleep(for: .milliseconds(50))
                    if abs(history.contentView.bounds.minY - last) < 0.5 { return }
                    last = history.contentView.bounds.minY
                }
            }
            try await settle()

            // Sem bloco pronto, a resposta não mostra texto nem ações.
            @MainActor func copyButtons() -> Int { app.elements.filter { $0.isButton && $0.label == "Copiar mensagem" }.count }
            let buttons = copyButtons(), height = history.documentView?.frame.height ?? 0
            append("Bloco um ainda sem fim")
            try await settle()
            #expect(app.text(containing: "Bloco um") == nil)
            #expect(copyButtons() == buttons)
            #expect(abs((history.documentView?.frame.height ?? 0) - height) < 1)

            func block(_ name: String) -> String { String(repeating: "Frase do bloco \(name). ", count: 30) + "\n\n" }
            /// Desenhos diferentes do alto da conversa com a rolagem já parada no fim. O surgimento do bloco novo, embaixo,
            /// não entra na faixa; só o deslize muda o que já estava ali.
            @MainActor func drawings(after change: () -> Void) async throws -> Int {
                change()
                var seen: [Data] = [], position: CGFloat?
                for _ in 0..<40 {
                    app.window.contentView?.layoutSubtreeIfNeeded()
                    let y = history.contentView.bounds.minY
                    if y != position { seen = []; position = y }
                    let image = try #require(strip(of: history))
                    if seen.last != image { seen.append(image) }
                    try await Task.sleep(for: .milliseconds(10))
                }
                return seen.count
            }
            @MainActor func expectAtEnd(sourceLocation: SourceLocation = #_sourceLocation) {
                #expect(distance() < ScrollFollow.tolerance, "o fim continua à vista", sourceLocation: sourceLocation)
                #expect(app.text(containing: "Ir para o fim") == nil, sourceLocation: sourceLocation)
            }

            for number in 1...4 {
                let drawn = try await drawings { append("\n\n" + block("\(number)")) }
                if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    #expect(drawn > 2, "o desenho passa por posições intermediárias")
                }
                expectAtEnd()
            }
            #expect(timeline.message(answer)?.shown.text.contains("Frase do bloco 4.") == true)

            // Blocos que chegam antes de o deslize anterior terminar não fazem a conversa desistir do fim.
            for number in 5...12 {
                append(block("\(number)"))
                app.window.contentView?.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(40))
            }
            // O texto longo é analisado em segundo plano: só depois de desenhado ele prova que o fim foi seguido.
            try await app.waitUntil("último bloco da rajada") { app.text(containing: "Frase do bloco 12.") != nil }
            try await settle()
            expectAtEnd()

            // Quem sobe no meio de um deslize para de seguir e não é puxado de volta.
            append(block("13"))
            app.window.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(40))
            history.contentView.scroll(to: NSPoint(x: 0, y: history.contentView.bounds.minY - 900))
            history.reflectScrolledClipView(history.contentView)
            let target = history.contentView.bounds.minY
            try await settle()
            let reading = history.contentView.bounds.minY
            #expect(abs(reading - target) < 1, "o deslize em curso não volta a puxar")
            append("Bloco novo lá embaixo.\n\n")
            try await app.wait("aviso de que há novidades") { app.text(containing: "Ir para o fim") }
            try await settle()
            #expect(abs(history.contentView.bounds.minY - reading) < 1)

            // Com o turno encerrado, o que chega é alcançado direto.
            try await app.press("Ir para o fim")
            try await settle()
            app.model.sessions.mutate(session.id) { $0.status = .completed }
            try await settle()
            let drawn = try await drawings {
                app.model.sessions.mutate(session.id) {
                    // Curta, para não alcançar a faixa medida: o surgimento dela não é deslize.
                    $0.messages.append(Message(role: .agent, text: String(repeating: "Frase do bloco final. ", count: 10)))
                }
            }
            #expect(drawn <= 2, "salta, sem deslizar")
            expectAtEnd()
        }
    }
}

/// Faixa de cima da área visível da conversa, como foi desenhada.
@MainActor
private func strip(of history: NSScrollView) -> Data? {
    let height = 200
    guard let layer = history.layer, let context = CGContext(
        data: nil, width: Int(history.bounds.width), height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    (layer.presentation() ?? layer).render(in: context)
    return context.makeImage()?.dataProvider?.data as Data?
}
