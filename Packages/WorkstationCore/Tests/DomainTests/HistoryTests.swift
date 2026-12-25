import Foundation
import Testing
@testable import Domain

@Suite("Fase 4: rebobinar, handoff e rascunhos guardados")
struct HistoryTests {
    func session() -> AgentSession {
        var s = AgentSession(title: "t", project: "p", selection: AgentSelection(providerID: ConnectorID("codex"), modelID: "m"))
        let u1 = Message(role: .user, text: "primeira")
        var a1 = Message(role: .agent, text: "resposta 1")
        a1.providerCheckpoint = "turn-1"
        let u2 = Message(role: .user, text: "segunda", contextSnapshot: [ContextItem(kind: .note, source: nil, title: "nota", externalID: nil, scope: nil)])
        var a2 = Message(role: .agent, text: "resposta 2")
        a2.providerCheckpoint = "turn-2"
        s.messages = [u1, a1, u2, a2]
        s.startActivityAnchored(ActivityItem(id: "x1", kind: .command, title: "ls"), after: a1.id)
        s.startActivityAnchored(ActivityItem(id: "x2", kind: .command, title: "pwd"), after: u2.id)
        return s
    }

    @Test func rewindRemovesTheMessageAndEverythingAfterIt() throws {
        var s = session()
        let target = s.messages[2]
        let rewound = s.rewind(toBefore: target.id)
        let removed = try #require(rewound)
        #expect(removed.text == "segunda")
        #expect(s.messages.map(\.text) == ["primeira", "resposta 1"])
        // Atividade ancorada no que ficou continua; a das mensagens removidas sai.
        #expect(s.activities.map(\.id) == ["x1"])
    }

    @Test func rewindOfUnknownOrAgentMessageDoesNothing() {
        var s = session()
        let unknown = s.rewind(toBefore: UUID())
        let agent = s.rewind(toBefore: s.messages[1].id)
        #expect(unknown == nil && agent == nil)
        #expect(s.messages.count == 4)
    }

    @Test func checkpointBeforeAMessageIsTheLastReplyBeforeIt() {
        let s = session()
        #expect(s.checkpoint(before: s.messages[2].id) == "turn-1")
        #expect(s.checkpoint(before: s.messages[0].id) == nil)
    }

    @Test func handoffKeepsTheMostRecentHistoryWithinBudget() {
        var messages: [Message] = []
        for i in 1...30 {
            messages.append(Message(role: .user, text: "pergunta \(i)"))
            messages.append(Message(role: .agent, text: String(repeating: "r", count: 300) + " \(i)"))
        }
        messages.append(Message(role: .system, text: "Nova sessão", marker: .newProviderSession))
        let summary = HandoffSummary.make(from: messages, budget: 2_000)
        #expect(summary.count <= 2_400)
        #expect(summary.contains("pergunta 30"))
        #expect(!summary.contains("pergunta 1\n"))
        #expect(summary.contains("mensagens anteriores omitidas"))
        #expect(!summary.contains("Nova sessão"))
    }

    @Test func handoffTruncatesVeryLongMessages() {
        let summary = HandoffSummary.make(from: [Message(role: .agent, text: String(repeating: "a", count: 10_000))], budget: 6_000)
        #expect(summary.count < 3_000)
        #expect(summary.contains("…"))
    }

    @Test func emptyHistoryHasNoHandoff() {
        #expect(HandoffSummary.make(from: [Message(role: .system, text: "x")], budget: 1_000).isEmpty)
    }

    @Test func stashKeepsTheNewestHundred() {
        var stash = DraftStash()
        for i in 1...105 { stash.add(StashedDraft(text: "rascunho \(i)", context: [], sessionTitle: "s")) }
        #expect(stash.entries.count == 100)
        #expect(stash.entries.first?.text == "rascunho 105")
        #expect(stash.entries.last?.text == "rascunho 6")
    }

    @Test func stashSkipsBlankDraftsAndRoundTrips() throws {
        var stash = DraftStash()
        stash.add(StashedDraft(text: "   ", context: [], sessionTitle: "s"))
        #expect(stash.entries.isEmpty)
        stash.add(StashedDraft(text: "ok", context: [ContextItem(kind: .note, source: nil, title: "n", externalID: nil, scope: nil)], sessionTitle: "s"))
        let decoded = try JSONDecoder().decode(DraftStash.self, from: JSONEncoder().encode(stash))
        #expect(decoded == stash)
        let id = try #require(stash.entries.first?.id)
        let taken = stash.take(id)
        #expect(taken?.text == "ok")
        #expect(stash.entries.isEmpty)
    }

    @Test func quoteContextKeepsTextAndComment() {
        let q = ContextItem.quote("Use o módulo X", comment: "por quê?")
        #expect(q.kind == .quote)
        #expect(q.scope == "Use o módulo X")
        #expect(q.comment == "por quê?")
        #expect(q.title == "Citação: Use o módulo X")
    }
}
