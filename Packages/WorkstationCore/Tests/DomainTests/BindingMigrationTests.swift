import Foundation
import Testing
@testable import Domain

/// Sessões nativas guardadas por agente e conta, e a leitura do campo único de antes.
@Suite("Sessões nativas de cada agente")
struct BindingMigrationTests {
    private let a = AgentSelection(providerID: ConnectorID("a"), modelID: "m"), b = AgentSelection(providerID: ConnectorID("b"), modelID: "o")

    private var worked: AgentSession {
        var s = AgentSession(title: "S", project: "P", workingDirectory: "/simulado/p", selection: a)
        s.messages = [Message(role: .user, text: "um", selection: a, runID: RunID("1")), Message(role: .agent, text: "dois", selection: a, runID: RunID("1")),
                      Message(role: .system, text: "aviso")]
        return s
    }

    /// Estado como as versões anteriores gravavam: um `providerSessionRef` e nenhum dos campos novos.
    private func legacy(_ s: AgentSession, ref: String?) throws -> AgentSession {
        var fields = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(s)) as? [String: Any])
        for key in ["bindings", "handoffs", "contextGeneration", "forkSourceThrough"] { fields[key] = nil }
        fields["providerSessionRef"] = ref
        return try JSONDecoder().decode(AgentSession.self, from: JSONSerialization.data(withJSONObject: fields))
    }

    @Test("a referência antiga passa a ser da conta selecionada e conhece a conversa até ali")
    func legacyReference() throws {
        let old = try legacy(worked, ref: "ref-antiga")
        #expect(old.providerSessionRef == "ref-antiga")
        let binding = try #require(old.binding(a.account))
        #expect(binding.confirmedThrough == old.messages[1].id && binding.workingDirectory == "/simulado/p")
        #expect(HandoffPlanner.plan(old, for: a.account).mode == .upToDate)
        #expect(old.messages.map(\.text) == ["um", "dois", "aviso"])
        #expect(old.binding(b.account) == nil)
    }

    @Test("estado antigo sem referência abre sem sessão nenhuma")
    func legacyWithoutReference() throws {
        let old = try legacy(worked, ref: nil)
        #expect(old.providerSessionRef == nil && old.bindings.isEmpty && old.handoffs.isEmpty && old.contextGeneration == 0)
    }

    @Test("gravar e ler de novo preserva a sessão de cada agente")
    func roundTrip() throws {
        var s = worked
        s.providerSessionRef = "ref-a"
        s.selection = b
        #expect(s.providerSessionRef == nil)
        s.providerSessionRef = "ref-b"
        let read = try JSONDecoder().decode(AgentSession.self, from: JSONEncoder().encode(s))
        #expect(read == s)
        #expect(read.binding(a.account)?.ref == "ref-a" && read.providerSessionRef == "ref-b")
    }

    @Test("outra conta do mesmo agente não vê a sessão")
    func accountsAreSeparate() {
        var s = worked
        s.providerSessionRef = "ref-a"
        s.selection.accountID = AccountID("empresa")
        #expect(s.providerSessionRef == nil)
    }

    @Test("mudar a pasta invalida a sessão nativa")
    func folderChange() {
        var s = worked
        s.providerSessionRef = "ref-a"
        s.workingDirectory = "/simulado/outra"
        #expect(s.validBinding(a.account) == nil)
        #expect(HandoffPlanner.plan(s, for: a.account).mode == .fresh)
    }

    @Test("desfazer mensagens só esquece quem já as tinha visto")
    func rewindDropsWhoSawIt() {
        var s = worked
        s.providerSessionRef = "ref-a"
        s.selection = b
        s.messages += [Message(role: .user, text: "tres", selection: b, runID: RunID("2")), Message(role: .agent, text: "quatro", selection: b, runID: RunID("2"))]
        s.providerSessionRef = "ref-b"
        let generation = s.contextGeneration
        s.rewind(toBefore: s.messages[3].id)
        #expect(s.binding(a.account)?.ref == "ref-a")
        #expect(s.binding(b.account) == nil)
        #expect(s.contextGeneration == generation + 1)
        s.rewind(toBefore: s.messages[0].id)
        #expect(s.bindings.isEmpty)
    }

    @Test("o ponto de retorno é o da sessão nativa atual da conta")
    func checkpoints() {
        var s = worked
        s.messages[1].providerCheckpoint = "ponto-a"
        s.messages.append(Message(role: .user, text: "tres", selection: b, runID: RunID("2")))
        var reply = Message(role: .agent, text: "quatro", selection: b, runID: RunID("2"))
        reply.providerCheckpoint = "ponto-b"
        s.messages.append(reply)
        s.messages.append(Message(role: .user, text: "cinco", selection: a, runID: RunID("3")))
        #expect(s.checkpoint(before: s.messages[5].id) == "ponto-a")
        s.selection = b
        #expect(s.checkpoint(before: s.messages[5].id) == "ponto-b")
        #expect(s.checkpoint(before: s.messages[3].id) == nil)
    }

    @Test("o ponto de antes de uma limpeza não serve à conversa nova")
    func checkpointBeforeClearing() {
        var s = worked
        s.messages[1].providerCheckpoint = "ponto-a"
        s.messages.append(Message(role: .system, text: "Nova sessão", marker: .newProviderSession))
        s.messages.append(Message(role: .user, text: "novo", selection: a, runID: RunID("2")))
        #expect(s.checkpoint(before: s.messages[4].id) == nil)
    }

    @Test("o uso de contexto fica com a conta do turno")
    func contextUsage() {
        var s = worked
        s.providerSessionRef = "ref-a"
        s.contextUsage = TokenUsage(contextTokens: 10, contextWindow: 100)
        s.select(b)
        #expect(s.contextUsage == nil)
        s.recordUsage(UsageRecord(runID: RunID("1"), providerID: a.providerID, accountID: a.account.accountID, modelID: "m", date: Date(),
                                  usage: TokenUsage(contextTokens: 40, contextWindow: 100)))
        #expect(s.contextUsage == nil)
        s.select(a)
        #expect(s.contextUsage?.contextTokens == 40)
    }

    @Test("os registros de entrega guardam só os últimos vinte")
    func recordLimit() {
        var s = worked
        for _ in 0..<25 {
            s.note(HandoffRecord(account: a.account, messageID: UUID(), generation: 0, plan: HandoffPlan(mode: .fresh)))
        }
        #expect(s.handoffs.count == HandoffRecord.limit)
    }

    @Test("ao reabrir o app, um envio em curso fica incerto, e um que nem saiu, recusado")
    func restoringDeliveries() {
        var s = worked
        var record = HandoffRecord(account: a.account, messageID: s.messages[0].id, generation: 0, plan: HandoffPlan(mode: .fresh))
        record.state = .sending
        s.note(record)
        s.note(HandoffRecord(account: a.account, messageID: UUID(), generation: 0, plan: HandoffPlan(mode: .fresh)))
        s.settleInterruptedDeliveries()
        #expect(s.handoffs.map(\.state) == [.uncertain, .failed])
        #expect(s.messages[0].state == .failed)
    }

    @Test("vínculo e registro guardam a conta como as seleções: sem ela, é a principal")
    func accountFollowsTheSelectionFormat() throws {
        let main = AgentAccountRef(ConnectorID("a"), .main), other = AgentAccountRef(ConnectorID("a"), AccountID("trabalho"))
        func keys(_ value: some Encodable) throws -> Set<String> {
            Set(try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any]).keys)
        }
        for account in [main, other] {
            let binding = ProviderSessionBinding(account: account, ref: "r", workingDirectory: nil)
            let record = HandoffRecord(account: account, messageID: UUID(), generation: 0, plan: HandoffPlan(mode: .fresh))
            #expect(try JSONDecoder().decode(ProviderSessionBinding.self, from: JSONEncoder().encode(binding)).account == account)
            #expect(try JSONDecoder().decode(HandoffRecord.self, from: JSONEncoder().encode(record)).account == account)
            for keys in [try keys(binding), try keys(record)] {
                #expect(keys.contains("providerID") && keys.contains("accountID") == !account.isMain && !keys.contains("account"))
            }
        }
    }
}
