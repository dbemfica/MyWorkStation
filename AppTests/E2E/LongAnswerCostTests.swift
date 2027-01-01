import AppKit
@testable import Application
import Domain
import Testing

/// Só a tela montada mostra quantos blocos da resposta continuam montados e quantos são refeitos quando chega mais um.
extension AppFlowTests {
    /// Trava de desempenho: conta views e corpos, não tempo.
    @Test("um bloco novo custa o mesmo numa resposta curta e numa longa", arguments: [false, true])
    func newBlockCostDoesNotGrowWithTheAnswer(plain: Bool) async throws {
        var mounted: [Int] = [], redrawn: [Int] = []
        for size in [20_000, 400_000] {
            try await HeadlessApp.run { app in
                defer { BodyCounter.contentPieces = nil }
                let (session, answer) = try await app.openLongAnswer(bytes: size, plain: plain)
                let history = try #require(app.history)
                mounted.append(try await app.settledViewCount(history))
                BodyCounter.contentPieces = 0
                for number in 0..<8 {
                    app.appendLong(longBlock("[novo-\(number)]", plain: plain), to: answer, in: session)
                    try await app.waitUntil("bloco \(number) à vista") { app.text(containing: "[novo-\(number)]") != nil }
                }
                redrawn.append(BodyCounter.contentPieces ?? 0)
            }
        }
        #expect(redrawn[0] > 0, "o contador funciona")
        // Cada texto montado tem a própria view de seleção; um pedaço de texto puro vale por dezenas de parágrafos.
        #expect(mounted[1] <= mounted[0] * 3 / 2, "views montadas: \(mounted)")
        #expect(redrawn[1] <= redrawn[0] * 3 / 2, "blocos refeitos: \(redrawn)")
    }

    @Test("rolar pela resposta longa mostra todo o texto, sem mudar a altura nem a posição")
    func scrollingKeepsEveryBlockInPlace() async throws {
        try await HeadlessApp.run { app in
            _ = try await app.openLongAnswer(bytes: 60_000)
            let history = try #require(app.history)
            try await app.waitUntil("trechos longe da janela em repouso") { app.text(containing: "[0]") == nil }
            let height = try #require(history.documentView).frame.height
            for fraction in [0.5, 0, 0.25, 0.75] {
                let y = ((height - history.contentView.bounds.height) * fraction).rounded()
                history.contentView.scroll(to: NSPoint(x: 0, y: y))
                history.reflectScrolledClipView(history.contentView)
                try await app.waitUntil("texto à vista em \(fraction)") { app.marksInView(history) >= 3 }
                try await Task.sleep(for: .milliseconds(200))
                #expect(abs(history.contentView.bounds.minY - y) < 1, "o leitor não é movido em \(fraction)")
                #expect(abs((history.documentView?.frame.height ?? 0) - height) < 1, "a altura é a mesma em \(fraction)")
            }
        }
    }

    @Test("com a janela em outra largura, os trechos em repouso são medidos de novo")
    func widthChangeMeasuresRestingChunksAgain() async throws {
        try await HeadlessApp.run { app in
            _ = try await app.openLongAnswer(bytes: 60_000)
            let history = try #require(app.history)
            _ = try await app.settledViewCount(history)
            @MainActor func scroll(to y: CGFloat) {
                history.contentView.scroll(to: NSPoint(x: 0, y: y))
                history.reflectScrolledClipView(history.contentView)
            }
            // Pelo começo: fora da tela, a pilha preguiçosa só estima a linha da pergunta depois da mudança de largura.
            scroll(to: 0)
            try await app.waitUntil("começo à vista") { app.text(containing: "[0]") != nil }
            let wide = try #require(history.documentView).frame.height
            app.window.setContentSize(NSSize(width: 1000, height: 820))
            // Trechos desmontados ainda com a altura antiga somariam bem menos.
            try await app.waitUntil("altura da coluna estreita") { (history.documentView?.frame.height ?? 0) > wide * 1.2 }
            _ = try await app.settledViewCount(history)
            let narrow = try #require(history.documentView).frame.height
            for fraction in [0.5, 0.9] {
                scroll(to: (narrow * fraction).rounded())
                try await app.waitUntil("texto à vista em \(fraction)") { app.marksInView(history) >= 3 }
                _ = try await app.settledViewCount(history)
                #expect(abs((history.documentView?.frame.height ?? 0) - narrow) < 1, "montar de novo não muda a altura em \(fraction)")
            }
        }
    }

    @Test("o texto com foco de seleção continua montado longe da janela")
    func selectedTextStaysMounted() async throws {
        try await HeadlessApp.run { app in
            let (session, answer) = try await app.openLongAnswer(bytes: 6_000)
            let history = try #require(app.history)
            let document = try #require(history.documentView)
            let selectable = try await app.wait("texto selecionável") {
                descendants(document).filter { $0.acceptsFirstResponder && $0.bounds.width > 200 && $0.bounds.height < 400 }
                    .max { $0.convert($0.bounds, to: document).maxY < $1.convert($1.bounds, to: document).maxY }
            }
            #expect(app.window.makeFirstResponder(selectable))
            for number in 0..<30 { app.appendLong(longBlock("[depois-\(number)]"), to: answer, in: session) }
            try await app.waitUntil("fim à vista") { app.text(containing: "[depois-29]") != nil }
            try await app.waitUntil("outros trechos em repouso") { app.text(containing: "[0]") == nil }
            #expect(selectable.window === app.window)
            #expect(app.window.firstResponder === selectable)
        }
    }
}

private func longBlock(_ mark: String, plain: Bool = false) -> String {
    mark + (plain ? "" : " com `código` e **ênfase**") + String(repeating: " palavra de exemplo", count: 27) + "\n\n"
}

@MainActor
func descendants(_ view: NSView) -> [NSView] { view.subviews.flatMap { [$0] + descendants($0) } }

@MainActor
private func viewCount(_ history: NSScrollView) -> Int { history.documentView.map { descendants($0).count } ?? 0 }

extension HeadlessApp {
    /// Abre uma conversa com uma resposta em andamento que já tem o tamanho pedido.
    func openLongAnswer(bytes: Int, plain: Bool = false) async throws -> (session: SessionID, answer: UUID) {
        try await connect("Agente simulado")
        try await press("Agentes")
        var session = try #require(model.sessions.selectedSession)
        var text = "", number = 0
        while text.utf8.count < bytes { text += longBlock("[\(number)]", plain: plain); number += 1 }
        let answer = Message(role: .agent, text: text, state: .streaming, selection: session.selection)
        session.status = .running
        session.messages = [Message(role: .user, text: "Pergunta simulada"), answer]
        model.sessions.revealPacing = RevealPacing(interval: .zero, idle: .seconds(60))
        model.sessions.restore(sessions: [session], selected: session.id, favorites: [])
        try await waitUntil("fim da resposta à vista") { self.text(containing: "[\(number - 1)]") != nil }
        return (session.id, answer.id)
    }

    func appendLong(_ text: String, to answer: UUID, in session: SessionID) {
        model.sessions.mutate(session, .stream(message: answer, activities: [])) { $0.messages[$0.messages.count - 1].text += text }
    }

    /// Views da conversa quando a quantidade para de mudar.
    func settledViewCount(_ history: NSScrollView) async throws -> Int {
        var last = 0, steady = 0
        try await waitUntil("quantidade de views estável") {
            let now = viewCount(history)
            // Abrir monta tudo uma vez, para medir; o que está longe sai depois.
            steady = now == last && now < 200 ? steady + 1 : 0
            last = now
            return steady >= 15
        }
        return last
    }

    /// Parágrafos de `longBlock` dentro da área visível da conversa.
    func marksInView(_ history: NSScrollView) -> Int {
        let visible = window.convertToScreen(history.convert(history.bounds, to: nil))
        return elements.filter { element in
            (element.label + element.value).contains("com código e ênfase") && element.children.isEmpty && element.frame.intersects(visible)
        }.count
    }
}
