import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

@MainActor
@Suite("Fase 4: histórico, edição e rascunhos")
struct SessionHistoryTests {
    let codex = ConnectorID("codex")
    let claude = ConnectorID("claude-code")
    let note = ContextItem(kind: .note, source: nil, title: "nota", externalID: nil, scope: nil)

    func make(_ caps: AgentRuntimeCapabilities = AgentRuntimeCapabilities(steer: true, queue: true, rewind: true, fork: true))
        -> (SessionsController, FakeAgentRuntime, SessionID) {
        let runtime = FakeAgentRuntime(providerID: codex)
        runtime.capabilities = caps
        let controller = SessionsController(runtimeResolver: { $0 == runtime.providerID ? runtime : nil })
        let id = controller.createSession(project: "P")
        controller.setSelection(id, AgentSelection(providerID: codex, modelID: "gpt"))
        return (controller, runtime, id)
    }

    func turn(_ c: SessionsController, _ r: FakeAgentRuntime, _ id: SessionID, _ text: String, reply: String,
              checkpoint: String? = nil, context: [ContextItem] = []) async {
        let before = r.requests.count
        c.updateDraft(id, text)
        for item in context { c.addContext(id, item) }
        #expect(c.submit(id))
        await r.waitForRequests(before + 1)
        r.emit(.accepted(runID: RunID("r\(before + 1)"), providerSessionRef: "thread-1"))
        r.emit(.messageCompleted(reply))
        if let checkpoint { r.emit(.checkpoint(checkpoint)) }
        r.emit(.completed)
        await c.waitUntilIdle(id)
    }

    // MARK: ↑/↓

    @Test func arrowsWalkThroughPreviousPromptsWithTheirContext() async {
        let (c, r, id) = make()
        await turn(c, r, id, "primeira", reply: "ok", context: [note])
        // O contexto fica na sessão depois do envio; sem ele, o segundo prompt sai sem itens.
        for item in c.session(id)?.context ?? [] { c.removeContext(id, item.id) }
        await turn(c, r, id, "segunda", reply: "ok")
        #expect(c.previousPrompt(id))
        #expect(c.session(id)?.draft == "segunda")
        #expect(c.previousPrompt(id))
        #expect(c.session(id)?.draft == "primeira")
        #expect(c.session(id)?.context.map(\.title) == ["nota"])
        #expect(!c.previousPrompt(id))
        #expect(c.nextPrompt(id))
        #expect(c.session(id)?.draft == "segunda")
        #expect(c.session(id)?.context.isEmpty == true)
        #expect(c.nextPrompt(id))
        #expect(c.session(id)?.draft == "")
        #expect(!c.nextPrompt(id))
    }

    @Test func arrowsDoNothingOverATypedDraft() async {
        let (c, r, id) = make()
        await turn(c, r, id, "primeira", reply: "ok")
        c.updateDraft(id, "escrevendo")
        #expect(!c.previousPrompt(id))
        #expect(c.session(id)?.draft == "escrevendo")
    }

    // MARK: Editar a partir de uma mensagem

    @Test func checkpointEventIsStoredOnTheReply() async {
        let (c, r, id) = make()
        await turn(c, r, id, "primeira", reply: "resposta", checkpoint: "U1")
        #expect(c.session(id)?.messages.last?.providerCheckpoint == "U1")
    }

    @Test func turnIdBecomesTheCheckpointWhenTheRuntimeSaysSo() async {
        let (c, r, id) = make(AgentRuntimeCapabilities(rewind: true, fork: true, turnIsCheckpoint: true))
        await turn(c, r, id, "primeira", reply: "resposta")
        #expect(c.session(id)?.messages.last?.providerCheckpoint == "r1")
    }

    @Test func editRewindsTheConversationAndForksTheProviderAtThePreviousReply() async {
        let (c, r, id) = make()
        await turn(c, r, id, "primeira", reply: "resposta 1", checkpoint: "U1")
        await turn(c, r, id, "segunda", reply: "resposta 2", checkpoint: "U2", context: [note])
        let second = try! #require(c.session(id)?.messages.first { $0.text == "segunda" })
        #expect(c.canEdit(id, messageID: second.id))
        #expect(c.editFromMessage(id, messageID: second.id))
        let s = try! #require(c.session(id))
        #expect(s.messages.map(\.text) == ["primeira", "resposta 1"])
        #expect(s.draft == "segunda")
        #expect(s.context.map(\.title) == ["nota"])
        #expect(s.providerSessionRef == nil)

        await turn(c, r, id, "segunda, melhor", reply: "ok")
        #expect(r.requests.last?.forkFromRef == "thread-1")
        #expect(r.requests.last?.forkThroughRunID == RunID("U1"))
        #expect(r.requests.last?.text == "segunda, melhor")
    }

    @Test func editingTheFirstMessageStartsAFreshProviderSession() async {
        let (c, r, id) = make()
        await turn(c, r, id, "primeira", reply: "resposta 1", checkpoint: "U1")
        let first = try! #require(c.session(id)?.messages.first)
        #expect(c.editFromMessage(id, messageID: first.id))
        await turn(c, r, id, "outra", reply: "ok")
        #expect(r.requests.last?.forkFromRef == nil)
        #expect(r.requests.last?.providerSessionRef == nil)
    }

    @Test func editWithoutProviderRewindSendsAHandoffSummary() async {
        let (c, r, id) = make(AgentRuntimeCapabilities(steer: true, queue: true))
        await turn(c, r, id, "primeira", reply: "resposta 1")
        await turn(c, r, id, "segunda", reply: "resposta 2")
        let second = try! #require(c.session(id)?.messages.first { $0.text == "segunda" })
        #expect(c.editFromMessage(id, messageID: second.id))
        #expect(c.session(id)?.messages.last?.text.contains("resumo") == true)
        await turn(c, r, id, "nova segunda", reply: "ok")
        let text = r.requests.last?.text ?? ""
        #expect(text.contains("Usuário: primeira"))
        #expect(text.contains("Agente: resposta 1"))
        #expect(!text.contains("resposta 2"))
        #expect(text.hasSuffix("nova segunda"))
        #expect(r.requests.last?.forkFromRef == nil)
        #expect(c.session(id)?.pendingHandoff == false)
        // O texto mostrado na conversa é só o que o usuário escreveu.
        #expect(c.session(id)?.messages.contains { $0.role == .user && $0.text == "nova segunda" } == true)
    }

    @Test func editIsBlockedWhileTheAgentWorks() async {
        let (c, r, id) = make()
        await turn(c, r, id, "primeira", reply: "ok")
        c.updateDraft(id, "trabalhe")
        #expect(c.submit(id))
        await r.waitForRequests(2)
        let first = try! #require(c.session(id)?.messages.first)
        #expect(!c.canEdit(id, messageID: first.id))
        #expect(!c.editFromMessage(id, messageID: first.id))
    }

    // MARK: Fork de uma resposta

    @Test func forkFromAnyReplyCopiesUpToItAndForksAtItsCheckpoint() async {
        let (c, r, id) = make()
        await turn(c, r, id, "primeira", reply: "resposta 1", checkpoint: "U1")
        await turn(c, r, id, "segunda", reply: "resposta 2", checkpoint: "U2")
        let reply = try! #require(c.session(id)?.messages.first { $0.text == "resposta 1" })
        #expect(c.fork(id, from: reply.id))
        let copy = try! #require(c.selectedSession)
        #expect(copy.id != id)
        #expect(copy.messages.map(\.text) == ["primeira", "resposta 1"])
        #expect(copy.forkSourceRef == "thread-1")
        #expect(copy.forkSourceRunID == RunID("U1"))
    }

    // MARK: Citar

    @Test func quotingAReplyAddsAQuoteChipWithComment() async {
        let (c, r, id) = make()
        await turn(c, r, id, "primeira", reply: "Use o módulo X para isso.")
        let reply = try! #require(c.session(id)?.messages.last)
        c.quote(id, messageID: reply.id, excerpt: "módulo X", comment: "por quê?")
        let item = try! #require(c.session(id)?.context.last)
        #expect(item.kind == .quote)
        #expect(item.scope == "módulo X")
        #expect(item.comment == "por quê?")
        c.setComment(id, itemID: item.id, "explique")
        #expect(c.session(id)?.context.last?.comment == "explique")
        c.quote(id, messageID: reply.id)
        #expect(c.session(id)?.context.last?.scope == "Use o módulo X para isso.")
    }

    // MARK: Rascunhos guardados

    @Test func stashSavesAndRestoresDraftWithContext() {
        let (c, _, id) = make()
        c.updateDraft(id, "ideia")
        c.addContext(id, note)
        #expect(c.stashDraft(id))
        #expect(c.session(id)?.draft == "")
        #expect(c.session(id)?.context.isEmpty == true)
        #expect(c.stash.entries.map(\.text) == ["ideia"])
        #expect(!c.stashDraft(id))

        let entry = c.stash.entries[0]
        #expect(c.restoreStashed(id, entry.id))
        #expect(c.session(id)?.draft == "ideia")
        #expect(c.session(id)?.context.map(\.title) == ["nota"])
        #expect(c.stash.entries.isEmpty)
    }

    @Test func restoringOverADraftStashesTheCurrentOneFirst() {
        let (c, _, id) = make()
        c.updateDraft(id, "antigo")
        #expect(c.stashDraft(id))
        c.updateDraft(id, "atual")
        #expect(c.restoreStashed(id, c.stash.entries[0].id))
        #expect(c.session(id)?.draft == "antigo")
        #expect(c.stash.entries.map(\.text) == ["atual"])
    }

    @Test func stashIsPersistedInTheState() throws {
        var stash = DraftStash()
        stash.add(StashedDraft(text: "x", context: [], sessionTitle: "s"))
        var state = PersistedState(sessions: [], selectedSessionID: nil, preferences: Preferences())
        state.draftStash = stash
        let decoded = try JSONDecoder().decode(PersistedState.self, from: JSONEncoder().encode(state))
        #expect(decoded.draftStash.entries.map(\.text) == ["x"])
        // Estado antigo, sem a lista.
        let old = try JSONDecoder().decode(PersistedState.self, from: Data(#"{"schemaVersion":2}"#.utf8))
        #expect(old.draftStash.entries.isEmpty)
    }

    // MARK: Troca de agente

    @Test func switchingAgentsMidSessionCarriesAHandoffSummary() async {
        let codexRuntime = FakeAgentRuntime(providerID: codex)
        let claudeRuntime = FakeAgentRuntime(providerID: claude)
        let c = SessionsController(runtimeResolver: { $0 == codexRuntime.providerID ? codexRuntime : ($0 == claudeRuntime.providerID ? claudeRuntime : nil) })
        let id = c.createSession(project: "P")
        c.setSelection(id, AgentSelection(providerID: codex, modelID: "gpt"))
        await turn(c, codexRuntime, id, "planeje", reply: "plano pronto")
        c.setSelection(id, AgentSelection(providerID: claude, modelID: "sonnet"))
        #expect(c.session(id)?.pendingHandoff == true)
        #expect(c.session(id)?.messages.last?.role == .system)
        #expect(c.session(id)?.messages.last?.text.contains("resumo do histórico") == true)
        await turn(c, claudeRuntime, id, "implemente", reply: "feito")
        let text = claudeRuntime.requests.last?.text ?? ""
        #expect(text.contains("Agente: plano pronto"))
        #expect(text.hasSuffix("implemente"))
        #expect(c.session(id)?.pendingHandoff == false)
    }

    @Test func switchingAgentsInAnEmptySessionNeedsNoHandoff() {
        let (c, _, id) = make()
        c.setSelection(id, AgentSelection(providerID: claude, modelID: "sonnet"))
        #expect(c.session(id)?.pendingHandoff == false)
    }

    // MARK: Sugestão do próximo prompt

    @Test func promptSuggestionAppearsAfterTheTurnAndTabAcceptsIt() async {
        let (c, r, id) = make(AgentRuntimeCapabilities(promptSuggestion: true))
        c.promptSuggestionsEnabled = true
        r.suggestion = "Rode os testes"
        await turn(c, r, id, "primeira", reply: "ok")
        #expect(r.requests.last?.promptSuggestions == true)
        for _ in 0..<100 where c.session(id)?.promptSuggestion == nil { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(c.session(id)?.promptSuggestion == "Rode os testes")
        #expect(c.acceptPromptSuggestion(id))
        #expect(c.session(id)?.draft == "Rode os testes")
        #expect(c.session(id)?.promptSuggestion == nil)
    }

    @Test func typingDiscardsTheSuggestion() async {
        let (c, r, id) = make(AgentRuntimeCapabilities(promptSuggestion: true))
        c.promptSuggestionsEnabled = true
        r.suggestion = "Rode os testes"
        await turn(c, r, id, "primeira", reply: "ok")
        for _ in 0..<100 where c.session(id)?.promptSuggestion == nil { try? await Task.sleep(for: .milliseconds(5)) }
        c.updateDraft(id, "o")
        #expect(c.session(id)?.promptSuggestion == nil)
        #expect(!c.acceptPromptSuggestion(id))
    }

    @Test func suggestionsOffAreNotRequested() async {
        let (c, r, id) = make(AgentRuntimeCapabilities(promptSuggestion: true))
        c.promptSuggestionsEnabled = false
        r.suggestion = "x"
        await turn(c, r, id, "primeira", reply: "ok")
        #expect(r.requests.last?.promptSuggestions == false)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(c.session(id)?.promptSuggestion == nil)
    }
}
