import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

@MainActor
@Suite("Comandos personalizados: execução")
struct CommandSequenceTests {
    @MainActor final class Log { var notices: [SessionNotice.Kind] = []; var titles = 0 }

    @MainActor struct Bench {
        let c: SessionsController, r: FakeAgentRuntime, id: SessionID, log: Log
        var s: AgentSession { c.session(id)! }
        var texts: [String] { r.requests.map(\.text) }

        func submit(_ text: String) -> Bool {
            c.updateDraft(id, text)
            return c.submit(id)
        }
        /// Espera o pedido `n` e o agente aceitar.
        func accept(_ n: Int) async {
            await r.waitForRequests(n)
            #expect(r.requests.count == n)
            r.emit(.accepted(runID: RunID("r\(n)"), providerSessionRef: "ref"))
            await until { s.activeRunID == RunID("r\(n)") }
        }
        func finish(_ n: Int, _ answer: String = "feito") async {
            await accept(n)
            r.emit(.messageCompleted(answer))
            r.emit(.completed)
        }
        func until(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async {
            for _ in 0..<1000 where !condition() { try? await Task.sleep(for: .milliseconds(3)) }
            #expect(condition(), sourceLocation: sourceLocation)
        }
        /// Dá tempo para um disparo indevido aparecer.
        func quiet() async { try? await Task.sleep(for: .milliseconds(40)) }
        func stopped() async { await until { !c.isRunning(id) && !s.isRunningSequence } }
    }

    private static let caps = AgentRuntimeCapabilities(steer: true, queue: true, commands: true, compact: true, planMode: true)

    private func make(_ provider: String = "codex", caps: AgentRuntimeCapabilities = caps, grace: Duration = .milliseconds(20)) -> Bench {
        let r = FakeAgentRuntime(providerID: ConnectorID(provider))
        r.capabilities = caps
        let c = SessionsController(runtimeResolver: { $0 == r.providerID ? r : nil })
        c.backgroundGrace = grace
        let log = Log()
        c.onNotice = { log.notices.append($0.kind) }
        c.onTurnCompleted = { _ in log.titles += 1 }
        c.observe(r)
        let id = c.createSession(project: "P")
        c.setSelection(id, AgentSelection(providerID: r.providerID, modelID: "m"))
        return Bench(c: c, r: r, id: id, log: log)
    }

    private let clean = CustomCommand(name: "clean", prompt: "Limpe")
    private let resume = CustomCommand(name: "resumir", prompt: "Resuma")
    private func review(before: [CommandStep]? = nil, after: [CommandStep]? = nil) -> CustomCommand {
        CustomCommand(name: "codereview", prompt: "Revise", before: before ?? [CommandStep(.custom(clean.id))], after: after ?? [CommandStep(.custom(resume.id))])
    }
    private func example(_ provider: String = "codex", grace: Duration = .milliseconds(20)) -> Bench {
        let b = make(provider, grace: grace)
        b.c.customCommands = [clean, resume, review()]
        return b
    }

    // MARK: Ordem e conversa

    @Test(arguments: ["codex", "claude-code", "github-copilot", "cursor", "gemini"])
    func theExampleRunsInOrderInEveryAgent(provider: String) async {
        let b = example(provider)
        #expect(b.submit("/CodeReview foque na autenticação"))
        #expect(b.s.draft.isEmpty)
        await b.finish(1)
        await b.finish(2)
        await b.finish(3)
        await b.stopped()
        #expect(b.texts == ["Limpe", "Revise\n\nfoque na autenticação", "Resuma"])
        #expect(b.s.status == .completed)
        #expect(b.s.commandSequence == nil)
        #expect(b.log.notices == [.completed])
        #expect(b.log.titles == 1)
        let users = b.s.messages.filter { $0.role == .user }
        #expect(users.map(\.text) == ["/CodeReview foque na autenticação", "/clean", "/codereview", "/resumir"])
        #expect(users.map { $0.step?.position } == [nil, 1, 2, 3])
        #expect(b.s.promptHistory == ["/CodeReview foque na autenticação"])
        #expect(b.s.title == "/CodeReview foque na autenticação")
        #expect(b.c.previousPrompt(b.id))
        #expect(b.s.draft == "/CodeReview foque na autenticação")
        #expect(!b.c.previousPrompt(b.id))
    }

    @Test func withoutStepsItIsOneMessage() async {
        let b = make()
        b.c.customCommands = [clean]
        #expect(b.submit("/clean só Swift"))
        await b.finish(1)
        await b.stopped()
        #expect(b.texts == ["Limpe\n\nsó Swift"])
        let user = b.s.messages.filter { $0.role == .user }
        #expect(user.map(\.text) == ["/clean só Swift"])
        #expect(user.first?.step == nil)
        #expect(user.first?.delivered == "Limpe\n\nsó Swift")
        #expect(b.log.notices == [.completed])
    }

    @Test func thePromptIsNotReadAsACommand() async {
        let b = make()
        b.c.customCommands = [CustomCommand(name: "x", prompt: "/clear")]
        #expect(b.submit("/x"))
        await b.accept(1)
        #expect(b.texts == ["/clear"])
        #expect(b.r.requests[0].command == nil)
    }

    @Test func anUnknownCommandStillGoesToTheAgent() async {
        let b = example()
        #expect(b.submit("/outro coisa"))
        await b.accept(1)
        #expect(b.texts == ["/outro coisa"])
    }

    @Test func onlyTheMainTurnHasTheContextAndTheAttachments() async {
        let b = example()
        b.c.addContext(b.id, .quote("trecho", comment: nil))
        b.c.addAttachment(b.id, Attachment.pastedText("colado"))
        #expect(b.submit("/codereview"))
        #expect(b.s.draftAttachments.isEmpty)
        for n in 1...3 { await b.finish(n) }
        await b.stopped()
        #expect(b.r.requests.map(\.context.count) == [0, 1, 0])
        #expect(b.r.requests.map(\.attachments.count) == [0, 1, 0])
    }

    // MARK: Falhas

    @Test(arguments: 1...3)
    func aFailureStopsTheRest(at position: Int) async {
        let b = example()
        #expect(b.submit("/codereview"))
        #expect(b.submit("depois"))
        for n in 1..<position { await b.finish(n) }
        await b.accept(position)
        b.r.emit(.failed(NormalizedError(code: "x", message: "token=segredo-ficticio")))
        await b.stopped()
        await b.quiet()
        #expect(b.r.requests.count == position)
        #expect(b.s.commandSequence?.state == .interrupted)
        #expect(b.s.queuedMessages.map(\.text) == ["depois"])
        #expect(b.s.messages.count { $0.role == .agent } == position - 1)
        let notice = b.s.messages.last { $0.role == .system }?.text ?? ""
        #expect(notice.contains("etapa \(position) de 3"))
        #expect(!notice.contains("segredo-ficticio"))
        #expect(b.log.notices == [.failed])
    }

    @Test func afterAnInterruptionTheNextSendReleasesTheQueue() async {
        let b = example()
        #expect(b.submit("/codereview"))
        #expect(b.submit("depois"))
        await b.accept(1)
        b.r.emit(.failed(NormalizedError(code: "x", message: "caiu")))
        await b.stopped()
        #expect(b.submit("siga"))
        await b.finish(2)
        await b.finish(3)
        #expect(b.texts == ["Limpe", "siga", "depois"])
        #expect(b.s.commandSequence == nil)
    }

    @Test func cancelStopsTheRest() async {
        let b = example()
        #expect(b.submit("/codereview"))
        await b.accept(1)
        await b.c.cancel(b.id)
        #expect(b.r.cancelled == [RunID("r1")])
        b.r.emit(.cancelled)
        await b.stopped()
        await b.quiet()
        #expect(b.r.requests.count == 1)
        #expect(b.s.status == .paused)
    }

    /// O agente pode terminar no instante em que a pessoa interrompe.
    @Test func cancelWinsOverATurnThatIsEnding() async {
        let b = example()
        #expect(b.submit("/codereview"))
        await b.accept(1)
        await b.c.cancel(b.id)
        b.r.emit(.completed)
        await b.stopped()
        await b.quiet()
        #expect(b.r.requests.count == 1)
        #expect(b.s.commandSequence?.state == .interrupted)
    }

    @Test func aStreamThatEndsWithoutAnOutcomeIsNotSuccess() async {
        let b = example()
        #expect(b.submit("/codereview"))
        await b.accept(1)
        b.r.finishOwnTurn()
        await b.stopped()
        await b.quiet()
        #expect(b.r.requests.count == 1)
        #expect(b.s.commandSequence?.state == .interrupted)
    }

    @Test func aPlanWaitingForADecisionStopsTheRest() async {
        let b = example()
        b.c.setPlanning(b.id, true)
        #expect(b.submit("/codereview"))
        #expect(b.submit("depois"))
        await b.accept(1)
        b.r.emit(.planProposed("Plano"))
        b.r.emit(.completed)
        await b.stopped()
        await b.quiet()
        #expect(b.r.requests.count == 1)
        #expect(b.s.awaitsPlanDecision)
        #expect(b.s.queuedMessages.count == 1)
        #expect(b.log.notices == [.completed])
    }

    @Test func anOpenQuestionStopsTheRest() async {
        let b = example()
        #expect(b.submit("/codereview"))
        await b.accept(1)
        b.r.emit(.question("Qual pasta?"))
        b.r.emit(.completed)
        await b.stopped()
        await b.quiet()
        #expect(b.r.requests.count == 1)
    }

    @Test func anApprovalIsAnsweredAndTheSequenceGoesOn() async {
        let b = example()
        #expect(b.submit("/codereview"))
        await b.accept(1)
        let approval = ApprovalRequest(id: "a", runID: RunID("r1"), summary: "Executar", detail: nil)
        b.r.emit(.approvalRequested(approval))
        await b.until { b.s.status == .awaitingAction }
        await b.c.respond(b.id, approval: approval, decision: .approve)
        b.r.emit(.completed)
        await b.r.waitForRequests(2)
        #expect(b.texts.last == "Revise")
    }

    @Test func aDisconnectedAgentStopsBeforeTheNextStep() async {
        let r = FakeAgentRuntime(providerID: ConnectorID("codex"))
        @MainActor final class Link { var on = true }
        let link = Link()
        let c = SessionsController(runtimeResolver: { _ in link.on ? r : nil })
        let id = c.createSession(project: "P")
        c.setSelection(id, AgentSelection(providerID: r.providerID, modelID: "m"))
        c.customCommands = [clean, resume, review()]
        let b = Bench(c: c, r: r, id: id, log: Log())
        #expect(b.submit("/codereview"))
        await b.accept(1)
        link.on = false
        r.emit(.completed)
        await b.stopped()
        #expect(r.requests.count == 1)
        #expect(b.s.status == .failed)
        #expect(b.s.commandSequence?.index == 1)
    }

    // MARK: Segundo plano

    private let task = BackgroundTask(id: "t", title: "Baixar", startedAt: Date(timeIntervalSince1970: 1_800_000_000))

    private func waiting(_ b: Bench) async {
        #expect(b.submit("/codereview"))
        await b.accept(1)
        b.r.changeBackgroundTasks(b.id, [task])
        await b.until { b.s.backgroundWork != nil }
        b.r.emit(.completed)
        await b.until { !b.c.isRunning(b.id) }
    }

    @Test func theNextStepWaitsForTheBackgroundWork() async {
        let b = example()
        await waiting(b)
        #expect(b.submit("depois"))
        await b.quiet()
        #expect(b.r.requests.count == 1)
        #expect(b.s.queuedMessages.map(\.text) == ["depois"])
        b.r.changeBackgroundTasks(b.id, [])
        for n in 2...3 { await b.finish(n) }
        await b.accept(4)
        #expect(b.texts == ["Limpe", "Revise", "Resuma", "depois"])
        #expect(b.log.notices == [.completed])
    }

    @Test func theAgentResumingCountsAsTheSameStep() async {
        let b = example(grace: .seconds(5))
        await waiting(b)
        b.r.changeBackgroundTasks(b.id, [])
        b.r.startOwnTurn(b.id, runID: RunID("próprio"))
        await b.until { b.c.isRunning(b.id) }
        b.r.emit(.completed)
        await b.r.waitForRequests(2)
        #expect(b.texts == ["Limpe", "Revise"])
    }

    @Test func interruptingTheWaitStopsTheRest() async {
        let b = example()
        await waiting(b)
        await b.c.cancel(b.id)
        await b.quiet()
        #expect(b.r.stoppedBackground == [b.id])
        #expect(b.s.commandSequence?.state == .interrupted)
        #expect(b.s.status == .paused)
        #expect(b.r.requests.count == 1)
    }

    @Test func changingTheAccountDuringTheWaitDoesNotLeaveItHanging() async {
        let b = example()
        await waiting(b)
        b.c.setSelection(b.id, AgentSelection(providerID: ConnectorID("outro"), modelID: "n"))
        #expect(b.s.commandSequence?.state == .interrupted)
        #expect(b.r.requests.count == 1)
    }

    // MARK: Fila

    @Test func aQueuedSequenceKeepsTheCopyFromTheSend() async {
        let b = example()
        #expect(b.submit("primeiro"))
        await b.accept(1)
        #expect(b.submit("/codereview x"))
        #expect(b.s.queuedMessages.first?.sequence?.steps.count == 3)
        #expect(!b.c.canSendFirstQueuedNow(b.id))
        b.c.customCommands = []
        b.r.emit(.completed)
        for n in 2...4 { await b.finish(n) }
        await b.stopped()
        #expect(b.texts == ["primeiro", "Limpe", "Revise\n\nx", "Resuma"])
    }

    @Test func anOrdinaryQueuedTextDoesNotBecomeASequence() async {
        let b = make()
        #expect(b.submit("primeiro"))
        await b.accept(1)
        #expect(b.submit("/clean"))
        b.c.customCommands = [clean]
        b.r.emit(.completed)
        await b.r.waitForRequests(2)
        #expect(b.texts == ["primeiro", "/clean"])
    }

    @Test func bringingItBackRestoresTheContentAndUsesTheCurrentCommand() async {
        let b = example()
        #expect(b.submit("primeiro"))
        await b.accept(1)
        b.c.addContext(b.id, .quote("trecho", comment: nil))
        b.c.addAttachment(b.id, Attachment.pastedText("colado"))
        #expect(b.submit("/clean"))
        b.c.customCommands = [CustomCommand(id: clean.id, name: "clean", prompt: "Outro")]
        #expect(b.c.editLastQueued(b.id))
        #expect(b.s.draft == "/clean")
        #expect(b.s.draftAttachments.count == 1)
        #expect(b.s.context.count == 1)
        #expect(b.c.submit(b.id))
        #expect(b.s.queuedMessages.first?.sequence?.steps.first?.action == .prompt("Outro"))
    }

    @Test func nothingJumpsTheSequence() async {
        let b = example()
        b.c.sendWhileRunning = .steer
        #expect(b.submit("/codereview"))
        await b.accept(1)
        #expect(b.submit("/clean"))
        #expect(b.submit("texto"))
        #expect(b.s.queuedMessages.count == 2)
        #expect(!b.c.sendFirstQueuedNow(b.id))
        #expect(b.r.steers.isEmpty)
    }

    // MARK: Comandos do app e do agente

    @Test func clearStartsAnotherContextForTheNextSteps() async {
        let b = make()
        b.c.customCommands = [clean, review(before: [CommandStep(.custom(clean.id)), CommandStep(.app("clear"))], after: [])]
        #expect(b.submit("/codereview"))
        await b.finish(1)
        await b.r.waitForRequests(2)
        #expect(b.r.requests.map(\.providerSessionRef) == [nil, nil])
        #expect(b.r.closed == [b.id])
        #expect(b.s.messages.contains { $0.marker == .newProviderSession })
        #expect(b.r.requests[1].history == nil)
    }

    @Test func compactAndContextAreSteps() async {
        let b = make()
        b.c.customCommands = [review(before: [CommandStep(.app("compact")), CommandStep(.app("context"))], after: [])]
        #expect(b.submit("/codereview"))
        await b.finish(1)
        await b.finish(2)
        await b.stopped()
        #expect(b.r.requests.map(\.command) == [.compact, nil])
        #expect(b.s.messages.compactMap(\.step?.name) == ["compact", "context", "codereview"])
    }

    @Test func restartFinishesBeforeTheNextStep() async {
        let b = make()
        b.c.customCommands = [review(before: [CommandStep(.app("restart"))], after: [])]
        #expect(b.submit("/codereview"))
        await b.r.waitForRequests(1)
        #expect(b.r.restarts.count == 1)
    }

    @Test func aMissingCapabilityBlocksEverythingAndKeepsTheDraft() {
        let b = make(caps: AgentRuntimeCapabilities(commands: true))
        b.c.customCommands = [clean, review(after: [CommandStep(.app("compact"))])]
        #expect(!b.submit("/codereview x"))
        #expect(b.s.draft == "/codereview x")
        #expect(b.s.messages.isEmpty)
        #expect(b.s.lastError?.shownMessage.source.contains("/compact") == true)
        #expect(b.r.requests.isEmpty)
    }

    private func announce(_ b: Bench, _ commands: [String], n: Int = 1) async {
        #expect(b.submit("oi"))
        await b.accept(n)
        b.r.emit(.sessionInfo(RuntimeSessionInfo(commands: commands)))
        b.r.emit(.completed)
        await b.stopped()
    }

    @Test func anAgentCommandNeedsTheAnnouncement() async {
        let b = make()
        b.c.customCommands = [review(before: [CommandStep(.agent(ConnectorID("codex"), "lint"), arguments: "--all")], after: [])]
        #expect(!b.submit("/codereview"))
        b.c.updateDraft(b.id, "")
        await announce(b, ["lint"])
        #expect(b.submit("/codereview"))
        await b.finish(2)
        await b.r.waitForRequests(3)
        #expect(b.texts == ["oi", "/lint --all", "Revise"])
        #expect(b.c.announcedCommands() == [ConnectorID("codex"): ["lint"]])
    }

    @Test func anotherConversationOfTheSameFolderIsEnough() async {
        let b = make()
        b.c.customCommands = [review(before: [CommandStep(.agent(ConnectorID("codex"), "lint"))], after: [])]
        await announce(b, ["lint"])
        let other = b.c.createSession(project: "P")
        b.c.updateDraft(other, "/codereview")
        #expect(b.c.submit(other))
        let elsewhere = b.c.createSession(project: "Q", workingDirectory: "/tmp/outra")
        b.c.updateDraft(elsewhere, "/codereview")
        #expect(!b.c.submit(elsewhere))
    }

    @Test func aCommandOfAnotherAgentIsBlocked() async {
        let b = make()
        b.c.customCommands = [review(before: [CommandStep(.agent(ConnectorID("claude-code"), "lint"))], after: [])]
        await announce(b, ["lint"])
        #expect(!b.submit("/codereview"))
    }

    @Test func aBlockedQueuedSequenceStaysInTheQueue() async {
        let b = make(caps: AgentRuntimeCapabilities(queue: true))
        b.c.customCommands = [review(before: [CommandStep(.app("compact"))], after: [])]
        #expect(b.submit("oi"))
        await b.accept(1)
        #expect(b.submit("/codereview"))
        b.r.emit(.completed)
        await b.until { !b.c.isRunning(b.id) }
        #expect(b.s.queuedMessages.map(\.text) == ["/codereview"])
        #expect(b.s.lastError != nil)
        #expect(b.r.requests.count == 1)
    }

    // MARK: Gravação

    @Test func itIsRecordedBeforeTheFirstStep() async {
        let b = example()
        var recorded: Bool?
        b.c.commitState = { recorded = b.s.isRunningSequence && b.r.requests.isEmpty; return true }
        #expect(b.submit("/codereview"))
        await b.r.waitForRequests(1)
        #expect(recorded == true)
    }

    @Test func withoutTheRecordNothingIsSent() async {
        let b = example()
        b.c.commitState = { false }
        #expect(b.submit("/codereview x"))
        await b.stopped()
        await b.quiet()
        #expect(b.r.requests.isEmpty)
        #expect(b.s.draft == "/codereview x")
        #expect(b.s.messages.isEmpty)
        #expect(b.s.lastError != nil)
    }

    @Test func reopeningDoesNotSendAnything() async throws {
        let b = example()
        #expect(b.submit("/codereview"))
        #expect(b.submit("/codereview depois"))
        await b.finish(1)
        await b.accept(2)
        let saved = PersistedState(sessions: b.c.sessions, selectedSessionID: b.id, preferences: Preferences())
        let state = try JSONDecoder().decode(PersistedState.self, from: JSONEncoder().encode(saved)).preparedForRestore()
        let again = make()
        again.c.restore(sessions: state.sessions, selected: b.id, favorites: [])
        await again.quiet()
        let s = try #require(again.c.session(b.id))
        #expect(again.r.requests.isEmpty)
        #expect(s.commandSequence?.state == .interrupted)
        #expect(s.status == .paused)
        #expect(s.queuedMessages.first?.sequence?.steps.count == 3)
    }

    @Test func editingIsBlockedUntilTheEnd() async {
        let b = example()
        await waiting(b)
        let origin = b.s.messages[0].id
        #expect(!b.c.canEdit(b.id, messageID: origin))
        #expect(!b.c.restartAgentSession(b.id))
        await b.c.cancel(b.id)
        #expect(b.c.canEdit(b.id, messageID: origin))
        #expect(!b.c.canEdit(b.id, messageID: b.s.messages[1].id))
        #expect(b.c.editFromMessage(b.id, messageID: origin))
        #expect(b.s.commandSequence == nil)
        #expect(b.s.draft == "/codereview")
    }

    @Test func screensDoNotReceiveThePrompts() async {
        let b = example()
        #expect(b.submit("/codereview"))
        #expect(b.submit("/codereview"))
        let info = b.c.info(b.id)
        #expect(info?.commandSequence?.steps.map(\.name) == ["clean", "codereview", "resumir"])
        #expect(info?.commandSequence?.steps.allSatisfy { $0.action == .prompt("") } == true)
        #expect(info?.queuedMessages.first?.sequence?.steps.allSatisfy { $0.action == .prompt("") } == true)
    }
}
