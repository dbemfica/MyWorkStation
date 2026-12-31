import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

/// O ritmo do texto do agente conforme a janela: a sessão guarda tudo, e a tela só recebe no prazo.
@MainActor
@Suite("Trechos do agente conforme a visibilidade", .serialized)
struct StreamPaceTests {
    private let agent = ConnectorID("codex")
    private let pace = VirtualPace()

    @MainActor
    private final class Turn {
        let sessions: SessionsController
        let runtime: FakeAgentRuntime
        let id: SessionID
        var inputs = 0, notices: [SessionNotice.Kind] = []
        private var sent = 0

        init(_ sessions: SessionsController, _ runtime: FakeAgentRuntime, _ id: SessionID) {
            (self.sessions, self.runtime, self.id) = (sessions, runtime, id)
        }

        /// Entrega o trecho e espera o controlador recebê-lo, sem avançar o relógio.
        func chunk(_ event: AgentEvent) async {
            sent += 1
            runtime.emit(event)
            while inputs < sent { try? await Task.sleep(for: .microseconds(50)) }
        }

        func until(_ condition: () -> Bool) async {
            // Dorme em vez de girar: ocupar a thread principal atrasa os outros testes do processo.
            for _ in 0..<2_000 where !condition() { try? await Task.sleep(for: .milliseconds(1)) }
            #expect(condition())
        }

        var stored: String { sessions.session(id)?.messages.last { $0.role == .agent }?.text ?? "" }
        var timeline: SessionTimeline? { sessions.projection(id)?.timeline }
        /// O que a conversa montada recebeu.
        func onTimeline(_ timeline: SessionTimeline) -> String {
            sessions.session(id)?.messages.compactMap { timeline.message($0.id)?.message }.last { $0.role == .agent }?.text ?? ""
        }
    }

    private func turn(_ activity: WindowActivity) async -> Turn {
        let runtime = FakeAgentRuntime(providerID: agent)
        let sessions = SessionsController(runtimeResolver: { [agent] in $0 == agent ? runtime : nil })
        sessions.pace = pace
        sessions.catalog = [ModelDescriptor(id: "m", providerID: agent, displayName: "M", vendor: "V", efforts: [], defaultEffort: nil, speeds: [])]
        let id = sessions.createSession(project: "Sintético")
        sessions.setSelection(id, AgentSelection(providerID: agent, modelID: "m"))
        sessions.updateDraft(id, "Oi")
        sessions.send(id)
        await runtime.waitForRequests(1)
        runtime.emit(.accepted(runID: RunID("r1"), providerSessionRef: "t1"))
        let turn = Turn(sessions, runtime, id)
        await turn.until { sessions.session(id)?.activeRunID != nil }
        sessions.onStreamInput = { [weak turn] in turn?.inputs += 1 }
        sessions.onNotice = { [weak turn] in turn?.notices.append($0.kind) }
        sessions.setActivity(activity)
        return turn
    }

    @Test("oculta, a sessão recebe tudo e a tela nada; ao voltar, uma atualização só")
    func hiddenThenBack() async throws {
        let turn = await turn(.hidden)
        let timeline = try #require(turn.timeline)
        var expected = ""
        for i in 0..<600 {
            expected += "é\(i) "
            await turn.chunk(.textDelta("é\(i) "))
        }
        #expect(turn.onTimeline(timeline) == "" && pace.pending == 0)
        #expect(turn.stored.hasPrefix("é0 ") && turn.stored != expected, "o limite de eventos já levou uma parte à sessão")
        let revision = timeline.contentRevision
        turn.sessions.setActivity(.focused)
        #expect(turn.stored == expected && turn.onTimeline(timeline) == expected)
        #expect(timeline.contentRevision == revision + 1)
        #expect(pace.wakeups == 0)
        await turn.chunk(.textDelta("fim"))
        pace.advance(by: .milliseconds(33))
        #expect(turn.onTimeline(timeline) == expected + "fim")
    }

    @Test("256 KiB pendentes vão para a sessão sem mexer na tela nem nos prazos", arguments: WindowActivity.allCases)
    func byteLimit(activity: WindowActivity) async throws {
        let turn = await turn(activity)
        let timeline = try #require(turn.timeline)
        await turn.chunk(.textDelta("a"))
        let shown = turn.onTimeline(timeline)
        let small = String(repeating: "é", count: 100 * 1024)
        await turn.chunk(.textDelta(small))
        #expect(!turn.stored.hasSuffix("é"))
        await turn.chunk(.textDelta(small))
        #expect(turn.stored == "a" + small + small)
        let large = String(repeating: "z", count: 300 * 1024)
        await turn.chunk(.textDelta(large))
        #expect(turn.stored == "a" + small + small + large)
        #expect(turn.onTimeline(timeline) == shown)
        guard let interval = RefreshPace(activity).stream else { return #expect(pace.pending == 0) }
        #expect(pace.pending == 1)
        pace.advance(by: interval)
        #expect(turn.onTimeline(timeline) == turn.stored)
    }

    @Test("ler ou salvar leva o pendente à sessão, sem antecipar a tela", arguments: WindowActivity.allCases)
    func readingAbsorbs(activity: WindowActivity) async throws {
        let turn = await turn(activity)
        let timeline = try #require(turn.timeline)
        await turn.chunk(.textDelta("um "))
        await turn.chunk(.textDelta("dois"))
        let shown = turn.onTimeline(timeline)
        #expect(turn.sessions.currentSession(turn.id)?.messages.last?.text == "um dois")
        turn.sessions.absorbStreams()
        #expect(turn.onTimeline(timeline) == shown)
        turn.runtime.emit(.completed)
        await turn.sessions.waitUntilIdle(turn.id)
        #expect(turn.onTimeline(timeline) == "um dois")
        #expect(turn.sessions.projection(turn.id)?.info.status == .completed)
    }

    @Test("evento obrigatório chega sem avançar o relógio, com o texto anterior e um aviso só", arguments: WindowActivity.allCases)
    func mandatoryEvents(activity: WindowActivity) async throws {
        let approval = ApprovalRequest(id: "p", runID: RunID("r1"), summary: "ls", detail: nil)
        let question = QuestionRequest(id: "q", runID: RunID("r1"), questions: [UserQuestion(id: "a", text: "Qual?")])
        let cases: [(AgentEvent, SessionNotice.Kind?, SessionStatus)] = [
            (.approvalRequested(approval), .awaitingApproval, .awaitingAction),
            (.questionRequested(question), .awaitingAnswer, .awaitingAction),
            (.completed, .completed, .completed),
            (.failed(NormalizedError(code: "x", message: "falhou")), .failed, .failed),
            (.cancelled, nil, .paused),
        ]
        for (event, notice, status) in cases {
            let turn = await turn(activity)
            let timeline = try #require(turn.timeline)
            let start = pace.now
            await turn.chunk(.textDelta("um "))
            await turn.chunk(.textDelta("dois"))
            turn.runtime.emit(event)
            await turn.until { turn.sessions.session(turn.id)?.status == status && (notice == nil || !turn.notices.isEmpty) }
            #expect(turn.stored == "um dois" && turn.onTimeline(timeline) == "um dois")
            #expect(turn.notices == (notice.map { [$0] } ?? []))
            #expect(pace.now == start)
        }
    }

    @Test("trocar de estado cem vezes na mesma resposta não perde, não repete e não deixa espera sobrando")
    func manySwitches() async throws {
        let turn = await turn(.focused)
        let timeline = try #require(turn.timeline)
        var expected = ""
        for cycle in 0..<100 {
            for activity in [WindowActivity.visible, .covered, .hidden, .focused] {
                expected += "\(cycle)\(activity) "
                await turn.chunk(.textDelta("\(cycle)\(activity) "))
                turn.sessions.setActivity(activity)
                turn.sessions.setActivity(activity)
                #expect(pace.pending <= 1)
                pace.advance(by: .milliseconds(7))
            }
            #expect(turn.onTimeline(timeline) == expected)
        }
    }

    @Test("copiar a conversa ou citar a resposta no meio do turno leva o que ainda não apareceu", arguments: WindowActivity.allCases)
    func contentActions(activity: WindowActivity) async throws {
        let turn = await turn(activity)
        await turn.chunk(.textDelta("um "))
        turn.sessions.absorbStreams()
        await turn.chunk(.textDelta("dois"))
        let answer = try #require(turn.sessions.session(turn.id)?.messages.last { $0.role == .agent })
        turn.sessions.quote(turn.id, messageID: answer.id)
        #expect(turn.sessions.session(turn.id)?.context.first?.scope == "um dois")
        await turn.chunk(.textDelta(" três"))
        #expect(turn.sessions.fork(turn.id, from: answer.id))
        let copy = try #require(turn.sessions.selectedSessionID.flatMap { turn.sessions.session($0) })
        #expect(copy.id != turn.id && copy.messages.contains { $0.text == "um dois três" })
    }

    @Test("terminar com tarefa em segundo plano mantém a sessão trabalhando, com o compositor livre e sem aviso", arguments: WindowActivity.allCases)
    func backgroundWork(activity: WindowActivity) async throws {
        let turn = await turn(activity)
        let timeline = try #require(turn.timeline)
        turn.sessions.observe(turn.runtime)
        turn.runtime.changeBackgroundTasks(turn.id, [BackgroundTask(id: "t", title: "Baixar", startedAt: Date(timeIntervalSince1970: 0))])
        await turn.until { turn.sessions.session(turn.id)?.backgroundWork != nil }
        await turn.chunk(.textDelta("um "))
        await turn.chunk(.textDelta("dois"))
        turn.runtime.emit(.completed)
        await turn.sessions.waitUntilIdle(turn.id)
        let info = try #require(turn.sessions.info(turn.id))
        #expect(info.isAwaitingBackground && info.status == .completed && turn.notices.isEmpty)
        #expect(turn.onTimeline(timeline) == "um dois")
        turn.sessions.updateDraft(turn.id, "outra")
        #expect(turn.sessions.canSend(turn.id) && turn.sessions.pendingSubmitAction(turn.id) == nil)
        // Voltar ao foco não avisa de novo nem envia nada.
        turn.sessions.setActivity(.focused)
        #expect(turn.notices.isEmpty && turn.runtime.requests.count == 1)
    }

    @Test("resposta, uso e conta são os mesmos em todos os estados")
    func sameResult() async throws {
        struct Result: Equatable { var texts: [String], tokens: [Int?], accounts: Set<AccountID?>, selection: AgentSelection }
        var results: [WindowActivity: Result] = [:]
        for activity in WindowActivity.allCases {
            let turn = await turn(activity)
            for i in 0..<20 {
                await turn.chunk(.textDelta("e\u{301}\(i) "))
                if i % 5 == 0 { await turn.chunk(.usageUpdated(TokenUsage(inputTokens: i, outputTokens: 1))) }
            }
            turn.runtime.emit(.completed)
            await turn.sessions.waitUntilIdle(turn.id)
            let session = try #require(turn.sessions.session(turn.id))
            results[activity] = Result(texts: session.messages.map(\.text), tokens: session.usageRecords.map(\.usage.inputTokens),
                                       accounts: Set(session.usageRecords.map(\.accountID)), selection: session.selection)
        }
        let focused = try #require(results[.focused])
        #expect(!focused.tokens.isEmpty && focused.accounts.count == 1)
        for (activity, result) in results { #expect(result == focused, "\(activity)") }
    }

    // MARK: Gravação

    private func saver(_ turn: Turn, _ store: GatedPersistence) -> StateSaver {
        let saver = StateSaver(store: store, scheduler: pace, prepare: { turn.sessions.absorbStreams() }) {
            PersistedState(sessions: turn.sessions.sessions, selectedSessionID: nil, preferences: Preferences())
        }
        turn.sessions.onStreamInput = { [weak turn, weak saver] in turn?.inputs += 1; saver?.markDirty() }
        turn.sessions.onChange = { [weak saver] in saver?.markDirty() }
        return saver
    }

    private func settle(_ saver: StateSaver) async { while saver.isWriting { try? await Task.sleep(for: .microseconds(200)) } }

    @Test("60 s de dados: grava ao menos a cada 5 s, e nenhum estado grava mais que em foco")
    func continuousInput() async {
        var writes: [WindowActivity: Int] = [:]
        for activity in WindowActivity.allCases {
            let turn = await turn(activity), store = GatedPersistence()
            let saver = saver(turn, store)
            let start = pace.now
            var last = start, saved = 0
            for i in 0..<300 {
                await turn.chunk(.textDelta("\(i) "))
                pace.advance(to: start + .milliseconds((i + 1) * 200))
                await settle(saver)
                if store.saved.count > saved { saved = store.saved.count; last = pace.now }
                #expect(pace.now - last <= .milliseconds(5200))
            }
            pace.advance(by: .seconds(2))
            await settle(saver)
            #expect(store.saved.last?.sessions.first?.messages.last?.text == turn.stored)
            #expect(turn.stored.hasSuffix("299 "))
            writes[activity] = store.saved.count
        }
        #expect(WindowActivity.allCases.allSatisfy { writes[$0]! <= writes[.focused]! }, "\(writes)")
        #expect(writes[.focused]! <= 14)
    }

    @Test("um trecho único grava 400 ms depois de chegar, uma vez", arguments: WindowActivity.allCases)
    func singleChunk(activity: WindowActivity) async {
        let turn = await turn(activity), store = GatedPersistence()
        let saver = saver(turn, store)
        await turn.chunk(.textDelta("só"))
        pace.advance(by: .milliseconds(399))
        await settle(saver)
        #expect(store.saved.isEmpty)
        pace.advance(by: .milliseconds(1))
        await settle(saver)
        pace.advance(by: .seconds(10))
        await settle(saver)
        #expect(store.saved.count == 1)
        #expect(store.saved.first?.sessions.first?.messages.last?.text == "só")
    }

    @Test("confirmar e encerrar levam o lote pendente; a falha deixa a versão pendente")
    func commitAndDrain() async {
        let turn = await turn(.hidden), store = GatedPersistence()
        let saver = saver(turn, store)
        await turn.chunk(.textDelta("um "))
        store.failNext(1)
        #expect(await saver.commit() == false)
        #expect(saver.committed < saver.revision)
        #expect(await saver.commit())
        #expect(store.saved.last?.sessions.first?.messages.last?.text == "um ")
        await turn.chunk(.textDelta("dois"))
        #expect(await saver.drain())
        #expect(store.saved.last?.sessions.first?.messages.last?.text == "um dois")
    }
}
