import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

/// A busca guarda o texto normalizado de cada mensagem e só refaz o que mudou, com o mesmo resultado da regra do `Domain`.
@MainActor
@Suite("Índice da busca")
struct SessionSearchTests {
    let agent = ConnectorID("fake")
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func session(_ title: String, _ project: String, _ texts: [String], at offset: Double = 0) -> AgentSession {
        var s = AgentSession(title: title, project: project, selection: AgentSelection(providerID: agent, modelID: "m"))
        s.messages = texts.map { Message(role: .user, text: $0) }
        s.updatedAt = now.addingTimeInterval(offset)
        return s
    }

    private func make(_ sessions: [AgentSession]) -> SessionsController {
        let controller = SessionsController(runtimeResolver: { _ in nil })
        controller.now = { [now] in now }
        controller.restore(sessions: sessions, selected: nil, favorites: [])
        return controller
    }

    private var samples: [AgentSession] {
        var running = session("Execução", "Loja", ["Ação rápida"], at: 1)
        running.status = .running
        var archived = session("Arquivada", "Loja", ["ação antiga"], at: 2)
        archived.archivedAt = now
        var snoozed = session("Adiada", "Site", ["AÇÃO futura"], at: 3)
        snoozed.snoozedUntil = now.addingTimeInterval(60)
        var failed = session("Cafe\u{301} com leite", "Site", ["primeira PALAVRA", "segunda parte", ""], at: 4)
        failed.status = .failed
        return [running, archived, snoozed, failed, session("Vazia", "Ação", [], at: 5),
                session("Sinais", "Loja", ["👍🏽 ok", "\u{301}solto", "Straße İstanbul"], at: 6)]
    }

    @Test("mesmo resultado que a regra sem índice", arguments: [
        "", "  ", "acao", "AÇÃO", "palavra segunda", "café leite", "cafe\u{301}", "arte", "loja rapida", "nada", "👍", "👍🏽", "solto", "strasse", "istanbul", "a",
    ])
    func matchesTheReferenceRule(text: String) {
        let controller = make(samples)
        var filters = [SessionFilter(), SessionFilter(), SessionFilter(), SessionFilter()]
        filters[1].showArchived = true
        filters[1].showSnoozed = true
        filters[2].project = "Loja"
        filters[3].statuses = [.failed]
        for var filter in filters {
            filter.text = text
            func ids(_ sections: [SessionSection]) -> [String] { sections.map { "\($0.id) \($0.sessions.map(\.title))" } }
            let expected = SessionOrganizer.sections(controller.sessions, filter: filter, now: now)
            #expect(ids(controller.visibleSections(filter: filter)) == ids(expected))
        }
    }

    @Test("segunda busca, rascunho e renomear projeto não refazem o histórico; texto novo refaz só a mensagem")
    func onlyChangedTextIsNormalized() {
        let sessions = (0..<20).map { i in session("S\(i)", "P", (0..<50).map { "mensagem \($0) da sessão \(i)" }) }
        let controller = make(sessions)
        let id = sessions[3].id
        func search(_ text: String) -> [SessionID] {
            var filter = SessionFilter()
            filter.text = text
            return controller.visibleSections(filter: filter).flatMap(\.sessions).map(\.id)
        }
        #expect(search("mensagem").count == 20)
        let cold = controller.searchIndex.normalizations
        #expect(cold == 20 * 52)
        #expect(search("sessao 7").count >= 1)
        controller.updateDraft(id, "rascunho")
        #expect(search("rascunho").isEmpty)
        #expect(controller.searchIndex.normalizations == cold)

        controller.mutate(id) { $0.messages[49].text += " novidade" }
        #expect(search("novidade") == [id])
        #expect(controller.searchIndex.normalizations == cold + 1)
        controller.mutate(id) { $0.title = "Outro nome" }
        #expect(search("outro nome") == [id])
        #expect(controller.searchIndex.normalizations == cold + 2)
        controller.mutate(id) { $0.messages.removeLast() }
        #expect(search("novidade").isEmpty)
        #expect(controller.searchIndex.normalizations == cold + 2)

        // Sem busca, a memória é devolvida.
        _ = search("")
        #expect(controller.searchIndex.size == 0)
    }

    @Test("acima do limite de memória a busca continua certa e a memória não cresce")
    func respectsTheLimit() {
        var index = SessionSearchIndex(limit: 100)
        let sessions = (0..<5).map { session("S\($0)", "P", [String(repeating: "á", count: 30) + "\($0)"]) }
        for _ in 0..<2 {
            #expect(sessions.map { index.matches($0, words: ["a3"]) } == [false, false, false, true, false])
            #expect(index.size <= 100)
        }
    }
}

extension SessionSearchTests {
    @Test("letras compostas de formas diferentes e letra com marca combinada seguem a regra de referência",
          arguments: ["\u{D55C}\u{AE00}", "\u{1112}\u{1161}\u{11AB}", "k", "a", "1", "x\u{20E3}", "x"])
    func equivalentFormsMatchTheReferenceRule(word: String) {
        var s = AgentSession(title: "T", project: "P", selection: AgentSelection(providerID: ConnectorID("fake"), modelID: "m"))
        for text in ["\u{1112}\u{1161}\u{11AB}\u{1100}\u{1173}\u{11AF}", "\u{D55C}\u{AE00}", "\u{212A}", "1\u{20E3}", "x\u{20E3}", "zzz"] {
            s.messages = [Message(role: .user, text: text)]
            var filter = SessionFilter()
            filter.text = word
            var index = SessionSearchIndex()
            #expect(index.matches(s, words: filter.searchWords) == filter.matches(s, now: Date()), "\(text) / \(word)")
        }
    }
}
