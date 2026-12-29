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

    @Test("lista grande abre sem cascata, e a decisão não muda com a lista aberta")
    func largeListsOpenAtOnce() {
        let small = EntranceBatch(), large = EntranceBatch()
        _ = small.start(count: EntranceTiming.limit)
        _ = large.start(count: EntranceTiming.limit + 1)
        #expect(small.animates == true)
        #expect(large.animates == false)
        _ = small.start(count: EntranceTiming.limit + 1)
        _ = large.start(count: 1)
        #expect(small.animates == true)
        #expect(large.animates == false)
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
        // Outra lista, como o plano de outro turno, começa do zero mesmo com a mesma contagem.
        let memory = EntranceMemory()
        #expect(memory.batch(of: "a").start(count: 4) == 0)
        #expect(memory.batch(of: "a").start(count: 5) == 4)
        #expect(memory.batch(of: "b").start(count: 5) == 0)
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

    @Test("o item que sai e volta surge de novo, e o que ficou não repete")
    func returningItemEntersAgain() {
        let memory = EntranceMemory()
        memory.seed { ["lista/a", "lista/b"] }
        // "a" passa para outra seção e depois volta.
        memory.keep(["trabalhando/a", "lista/b"])
        #expect(memory.shouldEnter("trabalhando/a", reduceMotion: false))
        #expect(!memory.shouldEnter("lista/b", reduceMotion: false))
        memory.markShown("trabalhando/a")
        memory.keep(["lista/a", "lista/b"])
        #expect(memory.shouldEnter("lista/a", reduceMotion: false))
        #expect(!memory.shouldEnter("lista/b", reduceMotion: false))
    }

    @Test("só surge o que mudou de lugar: a primeira vez, a navegação e a troca de sessão aparecem direto")
    func onlyMovesEnter() {
        let memory = EntranceMemory()
        @MainActor func enters(_ item: String, at place: String) -> Bool {
            memory.place(item, at: place)
            let key = EntranceMemory.key(item, at: place)
            defer { memory.markShown(key) }
            return memory.shouldEnter(key, reduceMotion: false)
        }
        #expect(!enters("sessão", at: "lista"))
        #expect(!enters("sessão", at: "lista"))
        #expect(enters("sessão", at: "trabalhando"))
        #expect(enters("sessão", at: "lista"))
        // Painel já aberto na primeira vez; fechado e aberto de novo; e um que começou fechado.
        #expect(!enters("painel", at: "aberto"))
        memory.place("painel", at: nil)
        #expect(enters("painel", at: "aberto"))
        #expect(!enters("painel", at: "aberto"))
        memory.place("outro painel", at: nil)
        #expect(enters("outro painel", at: "aberto"))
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
