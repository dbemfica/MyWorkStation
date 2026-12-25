import Domain
import Testing

@MainActor
@Suite("Planejamento no app")
struct PlanModeAppTests {
    @Test("continuar planejando mantém o plano, religa o modo e leva ao compositor")
    func continuePlanningFocusesTheComposer() async throws {
        let model = await TestModel.make(connecting: TestModel.agent)
        let id = try await TestModel.send("/plan Corrija a soma", in: model)
        _ = model.sessions.setPlanning(id, false)
        let token = model.focusComposerToken
        model.continuePlanning(id)
        #expect(model.sessions.info(id)?.isPlanning == true)
        #expect(model.sessions.info(id)?.awaitsPlanDecision == true)
        #expect(model.focusComposerToken == token + 1)
    }

    @Test("o leitor de tela ouve que o plano está pronto")
    func planBadgeIsDescribed() {
        #expect(SessionCardStatus.badge(SessionBadge(kind: .plan)).label == "Plano pronto")
    }
}
