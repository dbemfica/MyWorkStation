import Foundation
import Testing
@testable import Domain

@Suite("Plano à espera de decisão")
struct PlanDecisionTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func planned(_ status: SessionStatus = .completed, implemented: Bool = false) -> AgentSession {
        let selection = AgentSelection(providerID: ConnectorID("codex"), modelID: "m")
        var s = AgentSession(title: "Tarefa", project: "App", selection: selection, status: status)
        var question = Message(role: .user, text: "Planeje")
        question.turnTiming = TurnTiming(startedAt: now.addingTimeInterval(-300))
        question.turnTiming?.finish(.completed, at: now.addingTimeInterval(-60))
        s.messages = [question]
        s.proposePlan("1. Ler", selection: selection)
        if implemented { s.planProposal?.implementationMessageID = UUID() }
        return s
    }

    @Test("o plano só espera decisão com a sessão parada")
    func waitsOnlyWhileIdle() {
        for status in [SessionStatus.completed, .available, .failed] { #expect(planned(status).awaitsPlanDecision) }
        for status in [SessionStatus.running, .awaitingAction, .paused] { #expect(!planned(status).awaitsPlanDecision) }
        #expect(!planned(implemented: true).awaitsPlanDecision)
        #expect(!AgentSession(title: "T", project: "P", selection: planned().selection).awaitsPlanDecision)
    }

    @Test("o card mostra o plano pronto no lugar da duração, mesmo com o agente desconectado")
    func cardShowsThePlan() {
        #expect(planned().cardStatus(now: now) == .badge(SessionBadge(kind: .plan)))
        #expect(planned().cardStatus(now: now, connection: .offline) == .badge(SessionBadge(kind: .plan)))
        #expect(planned(implemented: true).cardStatus(now: now) == .duration(240, isNew: true))
    }

    @Test("pergunta e falha vêm antes do plano")
    func moreUrgentStatesWin() {
        var asked = planned()
        asked.pendingQuestions = [QuestionRequest(id: "q", runID: RunID("r"), questions: [UserQuestion(id: "a", text: "Qual?")])]
        #expect(asked.badge(now: now)?.kind == .input)
        #expect(planned(.failed).badge(now: now)?.kind == .failed)
    }
}
