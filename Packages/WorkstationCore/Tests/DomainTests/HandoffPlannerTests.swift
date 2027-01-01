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

    @Test("citações, comentários e itens anexados às mensagens antigas vão junto; arquivo de fora do projeto, só pelo nome")
    func contextSnapshot() {
        var message = user("Corrija isto", a, run: "1")
        message.contextSnapshot = [.quote("a soma ignora o último item", comment: "comece por aqui"),
                                   ContextItem(kind: .workItem, source: nil, title: "Corrigir a soma", externalID: "42", scope: "Exemplo"),
                                   ContextItem(kind: .file, source: nil, title: "Soma.swift", externalID: "/simulado/p/Sources/Soma.swift", scope: "/simulado/p/Sources"),
                                   ContextItem(kind: .file, source: nil, title: "fora.txt", externalID: "/simulado/outra/fora.txt", scope: "/simulado/outra")]
        let text = texts(HandoffPlanner.plan(session([message]), for: b.account)).joined()
        for part in ["Corrija isto", "> a soma ignora o último item", "Comentário: comece por aqui", "Corrigir a soma (42)", "Sources/Soma.swift", "fora.txt"] {
            #expect(text.contains(part), "\(part)")
        }
        #expect(!text.contains("/simulado"))
    }

    // MARK: Ações

    private func activity(_ kind: ActivityItem.Kind, _ title: String, input: String? = nil, output: String = "saída secreta",
                          state: ActivityItem.State = .completed, after: UUID) -> ActivityItem {
        ActivityItem(id: UUID().uuidString, runID: RunID("1"), kind: kind, title: title, input: input, output: output, state: state, afterMessageID: after)
    }

    @Test("ações entram como registro, com caminho relativo e só a saída do que falhou; raciocínio e comandos do usuário ficam fora")
    func activities() throws {
        let message = user("um", a, run: "1")
        var s = session([message])
        var typed = activity(.command, "ls -la", after: message.id)
        typed.startedByUser = true
        s.activities = [activity(.fileChange, "Plano.swift", input: "/simulado/p/Sources/Plano.swift", after: message.id),
                        activity(.fileChange, "fora.txt", input: "/simulado/outra/fora.txt", after: message.id),
                        activity(.command, "swift build", after: message.id),
                        activity(.command, "swift test", output: "1 teste falhou em /simulado/p/Tests", state: .failed, after: message.id),
                        activity(.reasoning, "Raciocínio", after: message.id), typed,
                        activity(.toolCall, "Ler Plano.swift", after: message.id)]
        let plan = HandoffPlanner.plan(s, for: b.account)
        #expect(plan.entries.map(\.role) == [.user, .record])
        let record = try #require(plan.entries.last?.text)
        #expect(record.contains("Sources/Plano.swift") && record.contains("fora.txt") && record.contains("swift test (falhou)"))
        #expect(record.contains("1 teste falhou em Tests"))
        for hidden in ["saída secreta", "/simulado", "Raciocínio", "ls -la", "Ler Plano"] { #expect(!record.contains(hidden)) }
    }

    @Test("a falha leva o código de saída e o fim da saída, a partir de uma linha inteira")
    func failureOutput() throws {
        let message = user("um", a, run: "1")
        var s = session([message])
        var failed = activity(.command, "swift test", output: (1...400).map { "linha \($0) do teste" }.joined(separator: "\n"), state: .failed, after: message.id)
        failed.exitCode = 65
        s.activities = [failed]
        let record = try #require(texts(HandoffPlanner.plan(s, for: b.account)).last)
        #expect(record.contains("swift test (falhou, código 65)"))
        #expect(record.contains("linha 400 do teste") && !record.contains("linha 1 do teste"))
        #expect(record.count < HandoffPlanner.failureOutputLimit + 400)
        let lines = record.components(separatedBy: "\n").filter { $0.contains("do teste") }
        #expect(lines.allSatisfy { $0.trimmingCharacters(in: .whitespaces).hasPrefix("linha ") })
    }

    @Test("a falha já resolvida e as mais antigas vão sem a saída")
    func resolvedFailures() throws {
        let message = user("um", a, run: "1")
        var s = session([message])
        s.activities = [activity(.command, "swift test", output: "erro resolvido", state: .failed, after: message.id), activity(.command, "swift test", after: message.id)]
            + (1...5).map { activity(.command, "comando \($0)", output: "erro número \($0)", state: .failed, after: message.id) }
        let record = try #require(texts(HandoffPlanner.plan(s, for: b.account)).last)
        #expect(!record.contains("erro resolvido") && record.contains("swift test (falhou)"))
        #expect((1...5).filter { record.contains("erro número \($0)") } == [3, 4, 5])
    }

    @Test("a saída passa inteira pelo filtro antes do corte: um segredo não escapa pela metade")
    func outputRedaction() {
        let message = user("um", a, run: "1")
        var s = session([message])
        // O valor atravessa o ponto do corte.
        let value = String(repeating: "z", count: HandoffPlanner.failureOutputLimit + 500)
        s.activities = [activity(.command, "enviar", output: "início \(value) fim", state: .failed, after: message.id)]
        let record = texts(HandoffPlanner.plan(s, for: b.account, redact: { $0.replacingOccurrences(of: value, with: "[oculto]") })).last ?? ""
        #expect(record.contains("[oculto]") && !record.contains("zzz"))
        s.activities = [activity(.command, "enviar \(value)", after: message.id)]
        let title = texts(HandoffPlanner.plan(s, for: b.account, redact: { $0.replacingOccurrences(of: value, with: "[oculto]") })).last ?? ""
        #expect(title.contains("enviar [oculto]") && !title.contains("zzz"))
    }

    @Test("com arquivos alterados, o texto pede para ler de novo; sem eles, não")
    func rereadsChangedFiles() {
        let message = user("um", a, run: "1")
        var s = session([message])
        #expect(!HandoffText.introduction(HandoffPlanner.plan(s, for: b.account)).contains("leia de novo"))
        s.activities = [activity(.fileChange, "Plano.swift", input: "/simulado/p/Plano.swift", after: message.id)]
        #expect(HandoffText.introduction(HandoffPlanner.plan(s, for: b.account)).contains("leia de novo"))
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

    @Test("a falha com saída longa leva a última linha; sem o fim guardado, diz que ele não está disponível")
    func truncatedFailure() throws {
        let message = user("um", a, run: "1")
        var s = session([message])
        let output = (1...9_000).map { "linha \($0) do teste" }.joined(separator: "\n") + "\nFALHA_FINAL"
        var failed = activity(.command, "swift test", output: output, state: .failed, after: message.id)
        failed.exitCode = 65
        s.activities = [failed]
        let record = try #require(texts(HandoffPlanner.plan(s, for: b.account)).last)
        #expect(record.contains("FALHA_FINAL") && record.contains("código 65") && record.count < HandoffPlanner.failureOutputLimit + 400)
        s.activities[0].replaceOutput(String(repeating: "x", count: ActivityItem.outputLimit + 1))
        let unknown = try #require(texts(HandoffPlanner.plan(s, for: b.account)).last)
        #expect(unknown.contains("código 65") && unknown.contains("fim da saída indisponível") && !unknown.contains("xxx") && !unknown.contains("Fim da saída:"))
    }

    @Test("a mesma falha repetida ocupa uma linha e uma vaga de saída")
    func repeatedFailure() throws {
        let message = user("um", a, run: "1")
        var s = session([message])
        s.activities = ["primeiro", "segundo", "repetido", "repetido", "repetido"].map {
            activity(.command, $0, output: "erro do \($0)", state: .failed, after: message.id)
        }
        let record = try #require(texts(HandoffPlanner.plan(s, for: b.account)).last)
        #expect(record.components(separatedBy: "executou repetido").count == 2)
        for name in ["primeiro", "segundo", "repetido"] { #expect(record.contains("erro do \(name)")) }
    }

    @Test("só comandos levam saída, e uma ferramenta de mesmo nome não resolve a falha do comando")
    func onlyCommandsCarryOutput() throws {
        let message = user("um", a, run: "1")
        var s = session([message])
        s.activities = [activity(.command, "testar", output: "erro do comando", state: .failed, after: message.id),
                        activity(.mcpToolCall, "testar", after: message.id),
                        activity(.mcpToolCall, "consultar", output: "resposta externa", state: .failed, after: message.id),
                        activity(.fileChange, "Plano.swift", output: "+ diff", state: .failed, after: message.id)]
        let record = try #require(texts(HandoffPlanner.plan(s, for: b.account)).last)
        #expect(record.contains("erro do comando") && record.contains("usou consultar (falhou)") && record.contains("alterou Plano.swift (falhou)"))
        #expect(!record.contains("resposta externa") && !record.contains("+ diff"))
    }

    @Test("o aviso de arquivos alterados sai mesmo quando o registro deles não coube")
    func changedFilesWithoutRoom() {
        let first = user("um", a, run: "1"), last = user("dois", a, run: "2")
        var s = session([first, last])
        s.activities = [activity(.fileChange, "Antigo.swift", after: first.id)]
            + (1...200).map { activity(.command, "comando \($0) " + String(repeating: "x", count: 150), output: "", state: .failed, after: last.id) }
        let plan = HandoffPlanner.plan(s, for: b.account)
        #expect(!texts(plan).joined().contains("Antigo.swift"))
        #expect(plan.changedFiles)
    }

    @Test("citações, comentários, referências, arquivos e nomes de anexos passam pelo filtro; o texto digitado fica como está")
    func contextRedaction() {
        let value = "valor-sintetico"
        var message = user("Corrija \(value)", a, run: "1")
        message.contextSnapshot = [.quote("trecho útil \(value)", comment: "veja \(value)"),
                                   ContextItem(kind: .workItem, source: nil, title: "Item \(value)", externalID: "https://exemplo.test/\(value)", scope: value),
                                   ContextItem(kind: .file, source: nil, title: "a.txt", externalID: "/simulado/p/\(value).txt", scope: nil)]
        message.attachmentList = [Attachment(kind: .text, name: "\(value).txt", path: nil, mediaType: nil, byteCount: 1, text: "x")]
        let plan = HandoffPlanner.plan(session([message]), for: b.account, redact: { $0.replacingOccurrences(of: value, with: "[oculto]") })
        let text = texts(plan).joined()
        #expect(text.components(separatedBy: value).count == 2 && text.hasPrefix("Corrija \(value)"))
        #expect(text.contains("trecho útil [oculto]") && text.contains("Comentário: veja [oculto]") && text.contains("[oculto].txt"))
    }

    @Test("o título de várias linhas passa inteiro pelo filtro antes de virar uma linha")
    func multilineTitle() {
        let message = user("um", a, run: "1")
        var s = session([message])
        s.activities = [activity(.command, "enviar segredo-a\nsegredo-b", after: message.id)]
        let record = texts(HandoffPlanner.plan(s, for: b.account, redact: { $0.replacingOccurrences(of: "segredo-a\nsegredo-b", with: "[oculto]") })).last
        #expect(record?.contains("enviar [oculto]") == true)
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

    @Test("o pedido inicial, a última instrução e a última resposta vão inteiros; o que é longo no meio perde só o miolo")
    func essentialsAreWhole() throws {
        func long(_ name: String) -> String { "\(name)-começo " + String(repeating: "x", count: 7_000) + " \(name)-fim" }
        let s = session([user(long("pedido"), a, run: "1"), agent("certo", a, run: "1"), user("e", a, run: "2"), agent(long("meio"), a, run: "2"),
                         user(long("instrução"), a, run: "3"), agent(long("resposta"), a, run: "3")])
        let plan = HandoffPlanner.plan(s, for: b.account)
        let texts = texts(plan)
        for name in ["pedido", "instrução", "resposta"] { #expect(texts.contains(long(name)), "\(name)") }
        let middle = try #require(texts.first { $0.hasPrefix("meio-começo") })
        #expect(middle.hasSuffix("meio-fim") && middle.contains("trecho cortado") && middle.count <= HandoffPlanner.entryLimit)
        #expect(plan.trimmed == 1 && plan.omitted.isEmpty)
    }

    @Test("com espaço livre, nada é cortado: uma instrução de 40.000 caracteres ou os essenciais juntos")
    func wholeWhenItFits() {
        let only = "começo " + String(repeating: "x", count: 39_989) + " fim"
        let alone = HandoffPlanner.plan(session([user(only, a, run: "1")]), for: b.account, budget: 48_000)
        #expect(texts(alone) == [only] && alone.trimmed == 0 && alone.omitted.isEmpty)
        #expect(HandoffText.render(alone, marker: "abcd1234").count <= 48_000)
        let part = String(repeating: "y", count: 11_500)
        var s = session([user("1" + part, a, run: "1"), agent("2" + part, a, run: "1"), user("3" + part, a, run: "2"), agent("4" + part, a, run: "2")])
        s.messages.remove(at: 1)
        s.plan = AgentPlan(steps: [.init(text: part, status: .pending)], runID: RunID("2"))
        let together = HandoffPlanner.plan(s, for: b.account, budget: 48_000)
        #expect(together.entries.map { $0.text.first } == ["1", "3", "4", "P"] && together.trimmed == 0 && together.omitted.isEmpty)
        #expect(HandoffText.render(together, marker: "abcd1234").count <= 48_000)
    }

    @Test("acima do limite, um essencial sozinho usa o espaço todo, e os outros itens só tiram o que ocupam", arguments: [1_500, 4_000, 48_000])
    func essentialsUseTheSpareRoom(limit: Int) {
        let text = String(repeating: "x", count: 100_000)
        let alone = HandoffPlanner.plan(session([user(text, a, run: "1")]), for: b.account, budget: limit)
        let room = limit - HandoffPlanner.overhead
        #expect(alone.trimmed == 1 && alone.entries[0].text.count > room - 20)
        #expect(HandoffText.render(alone, marker: "abcd1234", mayRepeat: true).count <= limit)
        let s = session([user(text, a, run: "1"), agent("curta", a, run: "1"), user("meio", a, run: "2"), agent("ok", a, run: "2"), user("fim", a, run: "3")])
        let plan = HandoffPlanner.plan(s, for: b.account, budget: limit)
        #expect(texts(plan).dropFirst() == ["curta", "meio", "ok", "fim"] && plan.omitted.isEmpty)
        #expect(plan.entries[0].text.count > room - 120)
        #expect(HandoffText.render(plan, marker: "abcd1234", mayRepeat: true).count <= limit)
    }

    @Test("uma mensagem maior que o orçamento é cortada, contada e continua dentro do limite", arguments: [1_500, 4_000, 48_000])
    func trimming(limit: Int) {
        let text = "começo " + String(repeating: "x", count: 100_000) + " fim"
        var s = session([user(text, a, run: "1"), agent(text, a, run: "1"), user(text, a, run: "2"), agent(text, a, run: "2")])
        s.activities = [activity(.fileChange, "Plano.swift", after: s.messages[3].id)]
        let plan = HandoffPlanner.plan(s, for: b.account, budget: limit)
        #expect(plan.trimmed >= 3)
        #expect(plan.entries.first?.text.hasPrefix("começo") == true && plan.entries.first?.text.hasSuffix("fim") == true)
        #expect(HandoffText.render(plan, marker: "abcd1234", mayRepeat: true).count <= limit)
    }

    @Test("pouco espaço no destino diminui o orçamento; muito espaço não aumenta")
    func contextBudget() {
        #expect(HandoffPlanner.budget(for: nil) == 48_000)
        #expect(HandoffPlanner.budget(for: TokenUsage(contextTokens: 1_000, contextWindow: 1_000_000)) == 48_000)
        #expect(HandoffPlanner.budget(for: TokenUsage(contextTokens: 196_000, contextWindow: 200_000)) == 6_000)
        #expect(HandoffPlanner.budget(for: TokenUsage(contextTokens: 200_000, contextWindow: 200_000)) == HandoffPlanner.smallestBudget)
    }

    @Test("a mensagem atual sai do espaço do histórico, também sem saber a janela do destino")
    func reservedSpace() {
        let usage = TokenUsage(contextTokens: 190_000, contextWindow: 200_000)
        #expect(HandoffPlanner.budget(for: usage) == 15_000)
        #expect(HandoffPlanner.budget(for: usage, reserving: 10_000) == 10_000)
        #expect(HandoffPlanner.budget(for: usage, reserving: 1_000_000) == HandoffPlanner.smallestBudget)
        #expect(HandoffPlanner.budget(for: nil, reserving: 10_000) == 48_000)
        #expect(HandoffPlanner.budget(for: nil, reserving: 340_000) < 48_000)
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
