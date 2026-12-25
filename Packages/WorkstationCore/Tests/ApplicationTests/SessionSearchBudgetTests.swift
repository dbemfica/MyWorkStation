import Foundation
import Observation
import Testing
import Domain
@testable import Application

/// A busca ativa só é refeita quando muda algo que ela pesquisa ou mostra, e devolve a memória quando termina.
@MainActor
@Suite("Trava de desempenho da busca")
struct SessionSearchBudgetTests {
    private func make(_ count: Int = 5) -> (SessionsController, [SessionID]) {
        let sessions = (0..<count).map { i in
            var s = AgentSession(title: "S\(i)", project: "P", selection: AgentSelection(providerID: ConnectorID("fake"), modelID: "m"))
            s.messages = [Message(role: .user, text: "pergunta \(i)"), Message(role: .agent, text: "resposta \(i)")]
            return s
        }
        let controller = SessionsController(runtimeResolver: { _ in nil })
        controller.restore(sessions: sessions, selected: sessions[0].id, favorites: [])
        return (controller, sessions.map(\.id))
    }

    private func search(_ controller: SessionsController, _ text: String) -> [AgentSession] {
        var filter = SessionFilter()
        filter.text = text
        return controller.visibleSections(filter: filter).flatMap(\.sessions)
    }

    /// Quantas mudanças avisam quem lê a busca, com a leitura refeita antes de cada uma, como faz a tela.
    private func invalidations(_ controller: SessionsController, _ text: String, _ changes: [() -> Void]) -> Int {
        final class Counter: @unchecked Sendable { var count = 0 }
        let counter = Counter()
        for change in changes {
            withObservationTracking { _ = search(controller, text) } onChange: { counter.count += 1 }
            change()
        }
        return counter.count
    }

    @Test("digitar o rascunho não refaz a busca")
    func typingDoesNotSearchAgain() {
        let (controller, ids) = make()
        controller.updateDraft(ids[0], "a")
        #expect(invalidations(controller, "pergunta", (0..<10).map { i in { controller.updateDraft(ids[0], "rascunho \(i)") } }) == 0)
        #expect(controller.session(ids[0])?.draft == "rascunho 9")
    }

    @Test("saída de comando não refaz a busca")
    func commandOutputDoesNotSearchAgain() {
        let (controller, ids) = make()
        controller.updateDraft(ids[0], "a")
        #expect(invalidations(controller, "pergunta", (0..<10).map { _ in
            { controller.mutate(ids[0], .stream(message: nil, activities: [])) { _ in } }
        }) == 0)
    }

    @Test("texto, título, estado e lista avisam a busca, e o resultado acompanha")
    func searchableChangesAreSeen() throws {
        let (controller, ids) = make()
        let answer = try #require(controller.session(ids[1])?.messages.last?.id)
        #expect(invalidations(controller, "novidade", [{
            controller.mutate(ids[1], .stream(message: answer, activities: [])) { $0.messages[1].text += " novidade" }
        }]) == 1)
        #expect(search(controller, "novidade").map(\.id) == [ids[1]])

        #expect(invalidations(controller, "acrescentada", [{
            controller.mutate(ids[2]) { $0.messages.append(Message(role: .user, text: "acrescentada")) }
        }]) == 1)
        #expect(search(controller, "acrescentada").map(\.id) == [ids[2]])

        #expect(invalidations(controller, "batizada", [{ controller.mutate(ids[3], .info) { $0.title = "Batizada" } }]) == 1)
        #expect(search(controller, "batizada").map(\.id) == [ids[3]])

        #expect(invalidations(controller, "pergunta", [{ controller.archive(ids[4]) }, { controller.deleteSession(ids[3]) }]) == 2)
        #expect(Set(search(controller, "pergunta").map(\.id)) == Set(ids[0...2]))
    }

    @Test("a sessão alterada por último sobe no resultado")
    func orderFollowsTheLastChange() {
        let (controller, ids) = make()
        controller.updateDraft(ids[0], "a")
        #expect(invalidations(controller, "pergunta", [{ controller.updateDraft(ids[3], "b") }]) == 1)
        #expect(search(controller, "pergunta").first?.id == ids[3])
    }

    @Test("voltar à lista sem filtro devolve a memória da busca, também de sessão apagada")
    func leavingTheSearchReleasesTheIndex() {
        let (controller, ids) = make()
        #expect(search(controller, "pergunta").count == 5)
        #expect(controller.searchIndex.size > 0)
        controller.deleteSession(ids[2])
        _ = controller.sidebarOrder()
        #expect(controller.searchIndex.size == 0)
        #expect(search(controller, "pergunta").count == 4)
    }
}
