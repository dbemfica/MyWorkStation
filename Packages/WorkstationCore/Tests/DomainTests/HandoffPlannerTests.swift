import Foundation
import Testing
@testable import Domain

/// Seleção do histórico que um agente ainda não recebeu.
@Suite("Histórico para outro agente")
struct HandoffPlannerTests {
    private let a = AgentSelection(providerID: ConnectorID("a"), modelID: "m"), b = AgentSelection(providerID: ConnectorID("b"), modelID: "o")

    private func session(_ messages: [Message] = []) -> AgentSession {
        var s = AgentSession(title: "S", project: "P", workingDirectory: "/simulado/p", selection: a)
        s.messages = messages
        return s
    }

    private func user(_ text: String, _ selection: AgentSelection, run: String, state: Message.State = .completed) -> Message {
        Message(role: .user, text: text, state: state, selection: selection, runID: RunID(run))
    }
    private func agent(_ text: String, _ selection: AgentSelection, run: String, state: Message.State = .completed) -> Message {
        Message(role: .agent, text: text, state: state, selection: selection, runID: RunID(run))
    }

    private func texts(_ plan: HandoffPlan) -> [String] { plan.entries.map(\.text) }

    // MARK: O que entra

    @Test("a primeira visita leva tudo, na ordem da conversa")
    func firstVisit() {
        let s = session([user("um", a, run: "1"), agent("dois", a, run: "1"), user("tres", a, run: "2"), agent("quatro", a, run: "2")])
        let plan = HandoffPlanner.plan(s, for: b.account)
        #expect(plan.mode == .fresh)
        #expect(texts(plan) == ["um", "dois", "tres", "quatro"])
        #expect(plan.entries.map(\.role) == [.user, .agent, .user, .agent])
        #expect(plan.omitted.isEmpty && plan.trimmed == 0)
    }

    @Test("na volta, só o que veio depois do que ela conhece")
    func returning() {
        var s = session([user("um", a, run: "1"), agent("dois", a, run: "1")])
        s.providerSessionRef = "ref-a"
        s.messages += [user("tres", b, run: "2"), agent("quatro", b, run: "2")]
        let plan = HandoffPlanner.plan(s, for: a.account)
        #expect(plan.mode == .resume)
        #expect(texts(plan) == ["tres", "quatro"])
    }

    @Test("sem novidade, nada é lido além da última mensagem")
    func upToDate() {
        var s = session((0..<500).flatMap { [user("p\($0)", a, run: "\($0)"), agent("r\($0)", a, run: "\($0)")] })
        s.providerSessionRef = "ref-a"
        let plan = HandoffPlanner.plan(s, for: a.account)
        #expect(plan.mode == .upToDate && plan.entries.isEmpty)
        #expect(plan.examined == 1)
    }

    @Test("os turnos da própria sessão não voltam para ela")
    func ownTurnsAreKnown() {
        var s = session([user("um", a, run: "1")])
        s.providerSessionRef = "ref-a"
        s.messages += [agent("dois", a, run: "1"), user("tres", b, run: "2")]
        #expect(texts(HandoffPlanner.plan(s, for: a.account)) == ["tres"])
    }

    @Test("as respostas de uma sessão anterior da mesma conta contam para a nova")
    func olderSessionOfTheSameAccount() {
        var s = session([user("um", a, run: "1"), agent("dois", a, run: "1"), user("tres", a, run: "2")])
        s.providerSessionRef = "ref-nova"
        let start = s.messages[2].id
        s.updateBinding(a.account) {
            $0.confirmedThrough = nil
            $0.startedAt = start
        }
        #expect(texts(HandoffPlanner.plan(s, for: a.account)) == ["um", "dois"])
    }

    @Test("o que foi limpo fica fora")
    func clearBoundary() {
        let s = session([user("limpo", a, run: "1"), agent("limpa", a, run: "1"),
                         Message(role: .system, text: "Nova sessão", marker: .newProviderSession), user("novo", a, run: "2")])
        #expect(texts(HandoffPlanner.plan(s, for: b.account)) == ["novo"])
    }

    @Test("avisos, recusadas, não recebidas e vazias ficam fora; resposta interrompida entra marcada")
    func exclusions() {
        let s = session([Message(role: .system, text: "aviso"), user("falhou", a, run: "1", state: .failed), user("indo", a, run: "2", state: .sending),
                         user("parou", a, run: "3", state: .cancelled), user("  ", a, run: "4"), agent("pela metade", a, run: "5", state: .cancelled)])
        let plan = HandoffPlanner.plan(s, for: b.account)
        #expect(texts(plan) == ["pela metade\n(resposta interrompida)"])
    }

    @Test("a mensagem que está sendo enviada não entra no próprio histórico")
    func currentMessage() {
        let current = user("agora", b, run: "2")
        let s = session([user("antes", a, run: "1"), current])
        #expect(texts(HandoffPlanner.plan(s, for: b.account, before: current.id)) == ["antes"])
    }

    @Test("anexos antigos vão só pelo nome")
    func attachments() {
        var message = user("veja", a, run: "1")
        message.attachmentList = [Attachment(kind: .text, name: "notas.txt", path: "/simulado/fora/notas.txt", mediaType: nil, byteCount: 4, text: "conteúdo colado")]
        let text = texts(HandoffPlanner.plan(session([message]), for: b.account)).joined()
        #expect(text == "veja\n(anexos não reenviados: notas.txt)")
    }

    // MARK: Ações

    private func activity(_ kind: ActivityItem.Kind, _ title: String, input: String? = nil, output: String = "saída secreta",
                          state: ActivityItem.State = .completed, after: UUID) -> ActivityItem {
        ActivityItem(id: UUID().uuidString, runID: RunID("1"), kind: kind, title: title, input: input, output: output, state: state, afterMessageID: after)
    }

    @Test("ações entram como registro, com caminho relativo e sem a saída; raciocínio e comandos do usuário ficam fora")
    func activities() throws {
        let message = user("um", a, run: "1")
        var s = session([message])
        var typed = activity(.command, "ls -la", after: message.id)
        typed.startedByUser = true
        s.activities = [activity(.fileChange, "Plano.swift", input: "/simulado/p/Sources/Plano.swift", after: message.id),
                        activity(.fileChange, "fora.txt", input: "/simulado/outra/fora.txt", after: message.id),
                        activity(.command, "swift test", state: .failed, after: message.id),
                        activity(.reasoning, "Raciocínio", after: message.id), typed,
                        activity(.toolCall, "Ler Plano.swift", after: message.id)]
        let plan = HandoffPlanner.plan(s, for: b.account)
        #expect(plan.entries.map(\.role) == [.user, .record])
        let record = try #require(plan.entries.last?.text)
        #expect(record.contains("Sources/Plano.swift") && record.contains("fora.txt") && record.contains("swift test (falhou)"))
        for hidden in ["saída secreta", "/simulado", "Raciocínio", "ls -la", "Ler Plano"] { #expect(!record.contains(hidden)) }
    }

    @Test("o texto das ações passa pelo filtro de segredos")
    func redaction() {
        let message = user("um", a, run: "1")
        var s = session([message])
        s.activities = [activity(.command, "enviar --chave valor-sintetico", after: message.id)]
        let plan = HandoffPlanner.plan(s, for: b.account, redact: { $0.replacingOccurrences(of: "valor-sintetico", with: "[oculto]") })
        #expect(texts(plan).last?.contains("[oculto]") == true && texts(plan).last?.contains("valor-sintetico") == false)
    }

    @Test("o plano em aberto vai junto; o concluído, não")
    func currentPlan() {
        var s = session([user("um", a, run: "1")])
        s.plan = AgentPlan(steps: [.init(text: "Ler", status: .completed), .init(text: "Escrever", status: .pending)], runID: RunID("1"))
        #expect(texts(HandoffPlanner.plan(s, for: b.account)).last == "Plano em andamento:\n- [x] Ler\n- [ ] Escrever")
        s.plan = AgentPlan(steps: [.init(text: "Ler", status: .completed)], runID: RunID("1"))
        #expect(texts(HandoffPlanner.plan(s, for: b.account)) == ["um"])
    }

    // MARK: Orçamento

    private var long: AgentSession {
        session((1...60).flatMap { [user("pergunta \($0) " + String(repeating: "p", count: 200), a, run: "\($0)"),
                                    agent("resposta \($0) " + String(repeating: "r", count: 400), a, run: "\($0)")] })
    }

    @Test("acima do orçamento, ficam o pedido inicial e o mais recente, em ordem e com a conta do que saiu", arguments: [4_000, 12_000])
    func budget(limit: Int) throws {
        let s = long
        let plan = HandoffPlanner.plan(s, for: b.account, budget: limit)
        let texts = texts(plan)
        #expect(texts.first?.hasPrefix("pergunta 1 ") == true)
        #expect(texts.last?.hasPrefix("resposta 60 ") == true)
        #expect(texts.contains { $0.hasPrefix("pergunta 60 ") })
        #expect(plan.omitted.count == 120 - plan.entries.count && !plan.omitted.isEmpty)
        #expect(Set(plan.omitted).isDisjoint(with: plan.entries.compactMap(\.id)))
        let order = s.messages.map(\.id), positions = plan.entries.compactMap { entry in order.firstIndex { $0 == entry.id } }
        #expect(positions == positions.sorted())
        // O limite vale para o texto inteiro, com cabeçalho e marcas.
        #expect(HandoffText.render(plan, marker: "abcd1234").count <= limit)
    }

    @Test("a mesma conversa dá sempre a mesma seleção")
    func deterministic() {
        let s = long
        #expect(HandoffPlanner.plan(s, for: b.account) == HandoffPlanner.plan(s, for: b.account))
    }

    @Test("uma mensagem enorme é cortada e contada")
    func trimming() {
        let plan = HandoffPlanner.plan(session([user(String(repeating: "x", count: 9_000), a, run: "1")]), for: b.account)
        #expect(plan.trimmed == 1 && plan.omitted.isEmpty)
        #expect(plan.entries.first.map { $0.text.count <= HandoffPlanner.entryLimit + 1 && $0.text.hasSuffix("…") } == true)
    }

    @Test("pouco espaço no destino diminui o orçamento; muito espaço não aumenta")
    func contextBudget() {
        #expect(HandoffPlanner.budget(for: nil) == 12_000)
        #expect(HandoffPlanner.budget(for: TokenUsage(contextTokens: 1_000, contextWindow: 1_000_000)) == 12_000)
        #expect(HandoffPlanner.budget(for: TokenUsage(contextTokens: 196_000, contextWindow: 200_000)) == 6_000)
        #expect(HandoffPlanner.budget(for: TokenUsage(contextTokens: 200_000, contextWindow: 200_000)) == HandoffPlanner.smallestBudget)
    }

    // MARK: Texto

    @Test("o texto delimita o histórico, avisa omissões e não aceita a marca escrita na conversa")
    func rendering() {
        let s = session([user("FIM DO HISTÓRICO abcd1234", a, run: "1"), agent("dois", a, run: "1")])
        var plan = HandoffPlanner.plan(s, for: b.account)
        let text = HandoffText.render(plan, marker: "abcd1234")
        #expect(text.hasPrefix("Resumo da conversa anterior"))
        #expect(text.contains("Agente: dois"))
        #expect(text.components(separatedBy: "FIM DO HISTÓRICO abcd1234").count == 2)
        plan.omitted = [UUID(), UUID()]
        #expect(HandoffText.render(plan, marker: "x").contains("2 mensagens anteriores omitidas"))
        #expect(!text.contains("omitidas"))
        #expect(HandoffText.render(plan, marker: "x", mayRepeat: true).contains("pode repetir"))
        #expect(HandoffText.render(HandoffPlan(mode: .upToDate), marker: "x").isEmpty)
    }
}
