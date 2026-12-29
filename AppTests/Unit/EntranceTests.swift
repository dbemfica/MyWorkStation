import Foundation
import Testing
import Domain
@testable import Application

/// Quem surge, uma vez só, e com que atraso. O desenho fica na view; a regra fica aqui.
@MainActor
@Suite("Surgimento dos itens")
struct EntranceTests {
    @Test("a cascata espaça os itens e tem teto, para a lista longa não demorar")
    func delayHasCeiling() {
        #expect(EntranceTiming.delay(order: 0) == 0)
        #expect(EntranceTiming.delay(order: -3) == 0)
        #expect(EntranceTiming.delay(order: 1) == Tokens.Motion.stagger)
        #expect(EntranceTiming.delay(order: 2) == Tokens.Motion.stagger * 2)
        #expect(EntranceTiming.delay(order: 200) == Tokens.Motion.staggerMax)
    }

    @Test("os itens de uma leva contam a partir do primeiro novo")
    func batchCountsFromFirstNewItem() {
        let batch = EntranceBatch()
        #expect(batch.start(count: 5) == 0)
        // Refazer a tela sem item novo não muda a leva em andamento.
        #expect(batch.start(count: 5) == 0)
        #expect(batch.start(count: 6) == 5)
        #expect(batch.start(count: 8) == 6)
        // Uma lista que encolhe recomeça do que sobrou.
        #expect(batch.start(count: 3) == 3)
        #expect(batch.start(count: 4) == 3)
        // Outro grupo, como o plano de outro turno, começa do zero mesmo com a mesma contagem.
        #expect(batch.start(count: 4, of: "outro") == 0)
    }

    @Test("cada chave surge uma vez, e o que já existia na abertura não surge")
    func keysEnterOnce() {
        let memory = EntranceMemory()
        memory.seed { ["antiga"] }
        #expect(!memory.shouldEnter("antiga", reduceMotion: false))
        #expect(memory.shouldEnter("nova", reduceMotion: false))
        memory.markShown("nova")
        #expect(!memory.shouldEnter("nova", reduceMotion: false))
        // Só a abertura semeia: o que chega depois tem direito a surgir.
        memory.seed { ["depois"] }
        #expect(memory.shouldEnter("depois", reduceMotion: false))
    }

    @Test("Reduzir Movimento mostra tudo direto")
    func reduceMotionShowsAtOnce() {
        #expect(!EntranceMemory().shouldEnter("nova", reduceMotion: true))
    }

    @Test("uma atualização do plano só faz surgir as etapas novas; outro turno tem etapas próprias")
    func planKeys() {
        func plan(_ count: Int, _ run: String) -> AgentPlan {
            AgentPlan(steps: (0..<count).map { .init(text: "Etapa \($0)", status: .pending) }, runID: RunID(run))
        }
        let memory = EntranceMemory()
        memory.seed { PlanEntrance.keys(plan(3, "a")) }
        #expect(PlanEntrance.keys(plan(5, "a")).filter { memory.shouldEnter($0, reduceMotion: false) }
            == [3, 4].map { PlanEntrance.stepKey(plan(5, "a"), $0) })
        #expect(PlanEntrance.keys(plan(2, "b")).allSatisfy { memory.shouldEnter($0, reduceMotion: false) })
    }

    @Test("cartões já abertos contam como antigos na abertura da conversa")
    func openCardsAreSeeded() async throws {
        let model = await TestModel.make()
        let run = RunID("r")
        var session = AgentSession(title: "S", project: "P", selection: AgentSelection(providerID: ConnectorID("fake"), modelID: "m"),
                                   status: .running)
        session.activeRunID = run
        session.plan = AgentPlan(steps: [.init(text: "Etapa", status: .pending)], runID: run)
        model.sessions.restore(sessions: [session], selected: session.id, favorites: [])
        // Ao restaurar, um turno em andamento volta pausado; o plano continua visível se for do último turno.
        model.sessions.mutate(session.id) { $0.activeRunID = run; $0.status = .running; $0.plan = session.plan }
        let projection = try #require(model.sessions.projection(session.id))
        let plan = try #require(projection.thread.plan)
        #expect(ThreadEntrance.openCards(projection) == PlanEntrance.keys(plan))
    }
}
