import Foundation
import Observation
import Testing
import Domain
import TestSupport
@testable import Application

/// As telas leem projeções. Cada mudança publica só o que mudou, e a projeção sempre bate com a sessão salva.
@MainActor
@Suite("Projeção das sessões para as telas")
struct SessionProjectionTests {
    let agent = ConnectorID("fake")

    final class Counter: @unchecked Sendable { var count = 0 }

    /// Conta quantas mudanças invalidariam uma tela que lê `value`.
    private func observing(_ value: @escaping @MainActor () -> Void, during changes: [() -> Void]) -> Int {
        var invalidations = 0
        for change in changes {
            let counter = Counter()
            withObservationTracking(value) { counter.count += 1 }
            change()
            invalidations += counter.count
        }
        return invalidations
    }

    private func session(turns: Int, streaming: Bool = false) -> AgentSession {
        var s = AgentSession(title: "Sessão", project: "P", selection: AgentSelection(providerID: agent, modelID: "m"))
        for i in 0..<turns {
            let run = RunID("run-\(i)")
            var question = Message(role: .user, text: "Pergunta \(i)", runID: run)
            question.turnTiming = TurnTiming(startedAt: Date(timeIntervalSince1970: Double(i)))
            if !streaming || i < turns - 1 { question.turnTiming?.finish(.completed, at: Date(timeIntervalSince1970: Double(i) + 1)) }
            s.messages.append(question)
            s.messages.append(Message(role: .agent, text: "Resposta \(i)", state: streaming && i == turns - 1 ? .streaming : .completed,
                                      selection: s.selection, runID: run))
        }
        if streaming {
            s.status = .running
            s.activeRunID = RunID("run-\(turns - 1)")
        }
        return s
    }

    private func controller(_ sessions: [AgentSession], runtime: FakeAgentRuntime? = nil) -> SessionsController {
        let controller = SessionsController(runtimeResolver: { _ in runtime })
        controller.restore(sessions: sessions, selected: sessions.first?.id, favorites: [])
        return controller
    }

    /// A projeção montada aos poucos tem de ser igual à calculada do zero.
    private func expectMatches(_ controller: SessionsController, _ id: SessionID, _ what: String) {
        guard let s = controller.session(id), let p = controller.projection(id), let timeline = p.timeline else {
            Issue.record("sem projeção: \(what)")
            return
        }
        let blocks = ConversationTurn.blocks(in: s, hideActivity: controller.hidesActivity)
        #expect(timeline.blockIDs == blocks.map(\.id), "ordem dos blocos: \(what)")
        for block in blocks {
            guard let shown = timeline.block(block.id)?.block else { Issue.record("bloco ausente: \(what)"); continue }
            switch (block, shown) {
            case (.message(let a), .message(let b)): #expect(a.structure == b, "\(what)")
            case (.activities(_, let a), .activities(_, let b)): #expect(a.map(\.structure) == b, "\(what)")
            case (.turn(let a), .turn(let b)):
                #expect(a.status == b.status, "\(what)")
                #expect(a.messages.map(\.structure) == b.messages, "\(what)")
                #expect(a.activities.map(\.structure) == b.activities, "\(what)")
                #expect(a.generatedImages.map(\.id) == b.generatedImages.map(\.id), "\(what)")
            case (.segment(let a), .segment(let b)):
                #expect(a.id == b.id && a.subagents == b.subagents, "\(what)")
                #expect(a.activities.map(\.structure) == b.activities, "\(what)")
            case (.turnFiles(let a), .turnFiles(let b)): #expect(a.id == b.id && a.status == b.status, "\(what)")
            default: Issue.record("tipo de bloco: \(what)")
            }
        }
        for message in s.messages { #expect(timeline.message(message.id)?.message == message, "mensagem: \(what)") }
        for item in s.activities { #expect(timeline.activity(item.id)?.item == item, "atividade: \(what)") }
        #expect(p.draft == s.draft, "\(what)")
        #expect(p.isRunning == controller.isRunning(id), "\(what)")
        #expect(p.thread == SessionProjection.ThreadContext(s), "\(what)")
        #expect(p.contextUsage == s.contextUsage, "\(what)")
        #expect(p.updatedAt == s.updatedAt, "\(what)")
        #expect(p.badge(now: Date(timeIntervalSince1970: 0)) == s.badge(now: Date(timeIntervalSince1970: 0)), "selo: \(what)")
        #expect(p.info.status == s.status && p.info.title == s.title && p.info.selection == s.selection
                && p.info.pendingApprovals == s.pendingApprovals && p.info.queuedMessages == s.queuedMessages, "\(what)")
    }

    @Test("digitar não invalida a conversa, a lista nem a outra sessão")
    func typingOnlyInvalidatesTheDraft() throws {
        let a = session(turns: 3), b = session(turns: 1)
        let controller = controller([a, b])
        let pa = try #require(controller.projection(a.id)), pb = try #require(controller.projection(b.id))
        let timeline = try #require(pa.timeline)
        controller.updateDraft(a.id, "p")
        let typing = (0..<10).map { i in { controller.updateDraft(a.id, "palavra \(i)") } }

        #expect(observing({ _ = timeline.blockIDs; _ = timeline.contentRevision; _ = pa.thread }, during: typing) == 0)
        #expect(observing({ _ = pa.info; _ = pa.hasDraft; _ = controller.canSubmit(a.id) }, during: typing) == 0)
        #expect(observing({ _ = controller.sidebarOrder(); _ = pa.badge(now: .now) }, during: typing) == 0)
        #expect(observing({ _ = pb.draft; _ = pb.info }, during: typing) == 0)
        // O observador está ligado: o rascunho e a conversa avisam quando mudam de fato.
        #expect(observing({ _ = pa.draft }, during: typing) == 10)
        #expect(observing({ _ = timeline.blockIDs }, during: [{ controller.appendSystemMessage(a.id, "Aviso") }]) == 1)
        #expect(controller.session(a.id)?.draft == "palavra 9")
        #expect(controller.session(b.id)?.draft == "")
    }

    @Test("texto que chega atualiza só a mensagem em andamento")
    func streamingUpdatesOneNode() async throws {
        let runtime = FakeAgentRuntime(providerID: agent)
        let controller = controller([session(turns: 20)], runtime: runtime)
        controller.streamInterval = .milliseconds(1)
        let id = try #require(controller.selectedSessionID)
        let projection = try #require(controller.projection(id)), timeline = try #require(projection.timeline)
        controller.updateDraft(id, "Oi")
        #expect(controller.send(id))
        await runtime.waitForRequests(1)
        runtime.emit(.accepted(runID: RunID("r"), providerSessionRef: nil))
        runtime.emit(.textDelta("Começo"))
        await wait { controller.session(id)?.messages.last?.text == "Começo" }

        let rebuilds = timeline.rebuilds, revision = timeline.contentRevision
        let finished = timeline.blockIDs.dropLast().compactMap(timeline.block)
        let older = controller.session(id)?.messages.dropLast().map(\.id) ?? []
        let counter = Counter()
        withObservationTracking {
            _ = timeline.blockIDs
            _ = projection.info
            _ = projection.thread
            for node in finished { _ = node.block }
            for id in older { _ = timeline.message(id)?.message }
        } onChange: { counter.count += 1 }
        for i in 0..<10 {
            runtime.emit(.textDelta(" \(i)"))
            await wait { controller.session(id)?.messages.last?.text.hasSuffix(" \(i)") == true }
        }
        #expect(counter.count == 0)
        #expect(timeline.rebuilds == rebuilds)
        #expect(timeline.contentRevision > revision)
        expectMatches(controller, id, "depois dos trechos")
        runtime.emit(.completed)
        await controller.waitUntilIdle(id)
        expectMatches(controller, id, "fim do turno")
    }

    @Test("saída de comando não refaz blocos nem conta como conteúdo visível")
    func commandOutputStaysInItsNode() async throws {
        let runtime = FakeAgentRuntime(providerID: agent)
        let controller = controller([session(turns: 2)], runtime: runtime)
        controller.streamInterval = .milliseconds(1)
        let id = try #require(controller.selectedSessionID)
        let timeline = try #require(controller.projection(id)?.timeline)
        controller.updateDraft(id, "Oi")
        controller.send(id)
        await runtime.waitForRequests(1)
        runtime.emit(.accepted(runID: RunID("r"), providerSessionRef: nil))
        runtime.emit(.activityStarted(ActivityItem(id: "c", kind: .command, title: "ls", state: .running)))
        await wait { timeline.activity("c") != nil }
        #expect(timeline.commandStates["c"] == .running)

        let rebuilds = timeline.rebuilds, revision = timeline.contentRevision
        for i in 0..<10 {
            runtime.emit(.activityUpdated(ActivityUpdate(id: "c", outputDelta: "linha \(i)\n")))
            await wait { timeline.activity("c")?.item.output.contains("linha \(i)") == true }
        }
        #expect(timeline.rebuilds == rebuilds)
        #expect(timeline.contentRevision == revision)
        runtime.emit(.activityCompleted(ActivityUpdate(id: "c", exitCode: 0)))
        await wait { timeline.commandStates["c"] == .completed }
        #expect(timeline.contentRevision == revision + 1)
        expectMatches(controller, id, "comando concluído")
        runtime.emit(.completed)
        await controller.waitUntilIdle(id)
    }

    @Test("a projeção bate com a sessão depois de cada tipo de evento e de cada ação")
    func projectionFollowsEveryChange() async throws {
        let runtime = FakeAgentRuntime(providerID: agent)
        runtime.capabilities = AgentRuntimeCapabilities(steer: true)
        let controller = controller([session(turns: 3)], runtime: runtime)
        controller.streamInterval = .milliseconds(1)
        let id = try #require(controller.selectedSessionID)
        // Segura a conversa montada, como uma tela aberta.
        let timeline = try #require(controller.projection(id)?.timeline)
        controller.updateDraft(id, "Faça")
        expectMatches(controller, id, "rascunho")
        controller.send(id)
        expectMatches(controller, id, "envio")
        await runtime.waitForRequests(1)
        let run = RunID("r")
        let approval = ApprovalRequest(id: "a", runID: run, summary: "Rodar?", detail: nil)
        let patch = "diff --git a/a.txt b/a.txt\n--- a/a.txt\n+++ b/a.txt\n@@ -1 +1 @@\n-a\n+b\n"
        var image = ActivityItem(id: "img", kind: .imageGeneration, title: "Imagem", state: .running)
        image.previewImage = Data([1, 2, 3])
        let events: [AgentEvent] = [
            .accepted(runID: run, providerSessionRef: "ref"), .textDelta("Vou "), .textDelta("ver."),
            .activityStarted(ActivityItem(id: "c", kind: .command, title: "ls", state: .running)),
            .activityUpdated(ActivityUpdate(id: "c", outputDelta: "saída")), .activityUpdated(ActivityUpdate(id: "c", title: "ls -l")),
            .activityStarted(ActivityItem(id: "f", kind: .fileChange, title: "a.txt", state: .running)),
            .activityUpdated(ActivityUpdate(id: "f", outputDelta: patch)), .activityCompleted(ActivityUpdate(id: "f")),
            .activityStarted(image), .usageUpdated(TokenUsage(inputTokens: 10, outputTokens: 2)),
            .usageLimitsUpdated([]), .planUpdated(AgentPlan(steps: [AgentPlan.Step(text: "Passo", status: .inProgress)])),
            .subagent(SubagentInfo(id: "s", title: "Ajudante", status: .running)),
            .subagentEvent(subagentID: "s", event: .activityStarted(ActivityItem(id: "sc", kind: .command, title: "pwd", state: .running))),
            .activityCompleted(ActivityUpdate(id: "c", exitCode: 1, state: .failed)), .approvalRequested(approval),
            .question("Continuo?"), .messageCompleted("Resposta final"), .checkpoint("ponto"),
            .providerNotice(ProviderNotice(level: .warning, text: "Aviso")), .goalUpdated(SessionGoal(objective: "Meta", status: .active)),
        ]
        for event in events {
            runtime.emit(event)
            for _ in 0..<5 { await Task.yield() }
            try await Task.sleep(for: .milliseconds(3))
            expectMatches(controller, id, "\(event)")
        }
        await controller.respond(id, approval: approval, decision: .approve)
        expectMatches(controller, id, "aprovação respondida")
        controller.updateDraft(id, "oriente")
        controller.submit(id)
        await runtime.waitForSteers(1)
        expectMatches(controller, id, "orientação")
        controller.updateDraft(id, "/clear")
        controller.submit(id)
        expectMatches(controller, id, "comando na fila")
        controller.hidesActivity = true
        expectMatches(controller, id, "ações ocultas")
        controller.hidesActivity = false
        expectMatches(controller, id, "ações visíveis")
        runtime.emit(.completed)
        await controller.waitUntilIdle(id)
        expectMatches(controller, id, "fim")
        let first = try #require(controller.session(id)?.messages.first { $0.role == .user })
        controller.editFromMessage(id, messageID: first.id)
        expectMatches(controller, id, "rebobinada")
        #expect(timeline === controller.projection(id)?.timeline)
    }

    @Test("lista de sessões avisa entrada, saída, restauração e troca de projeto; IDs restaurados mostram o conteúdo novo")
    func listFollowsInsertionsAndRestores() throws {
        var a = session(turns: 1)
        let controller = controller([a])
        let kept = try #require(controller.projection(a.id)), timeline = try #require(kept.timeline)
        #expect(observing({ _ = controller.sessionIDs }, during: [{ controller.updateDraft(a.id, "x") }]) == 0)
        var created = a.id
        #expect(observing({ _ = controller.projection(a.id) }, during: [{ created = controller.createSession() }]) == 1)
        #expect(controller.infos.map(\.id) == controller.sessions.map(\.id))
        controller.deleteSession(created)
        #expect(controller.projection(created) == nil)
        a.messages.append(Message(role: .system, text: "restaurada"))
        controller.restore(sessions: [a], selected: a.id, favorites: [])
        #expect(controller.projection(a.id) === kept)
        #expect(timeline.message(a.messages[2].id) != nil)
        let project = controller.createProject(directory: URL(fileURLWithPath: "/sintetico/projeto"))
        let inside = try #require(controller.createSession(in: project.id))
        controller.renameProject(project.id, name: "Novo nome")
        #expect(controller.info(inside)?.project == "Novo nome")
    }

    @Test("lista filtrada segue a data exata: só avisa quando outra sessão passa à frente")
    func filteredListOrderFollowsTheLastChange() throws {
        let a = session(turns: 1), b = session(turns: 1)
        let controller = controller([a, b])
        let filter = SessionFilter(providerID: agent)
        @MainActor func order() -> [SessionID] { controller.visibleSections(filter: filter).flatMap(\.sessions).map(\.id) }
        controller.updateDraft(b.id, "b")
        #expect(order() == [b.id, a.id])
        #expect(observing({ _ = order() }, during: [{ controller.updateDraft(b.id, "bb") }]) == 0)
        #expect(observing({ _ = order() }, during: [{ controller.updateDraft(a.id, "a") }]) == 1)
        #expect(order() == [a.id, b.id])
    }

    @Test("conversa fechada solta o que estava montado")
    func timelineIsReleasedWhenUnused() throws {
        let controller = controller([session(turns: 2)])
        let projection = try #require(controller.selectedProjection)
        weak var released = projection.timeline
        #expect(released == nil)
        #expect(projection.timeline?.blockIDs.count == 4)
    }

    private func wait(_ condition: () -> Bool) async {
        for _ in 0..<400 where !condition() { try? await Task.sleep(for: .milliseconds(3)) }
        #expect(condition())
    }
}
