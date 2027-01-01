import Foundation

/// Sessão nativa de uma conta nesta conversa (thread do Codex, sessão do Claude Code…) e até onde ela conhece o histórico.
public struct ProviderSessionBinding: Hashable, Sendable, Codable {
    public private(set) var providerID: ConnectorID
    /// Sem valor, é a conta principal, como em `AgentSelection`.
    public private(set) var accountID: AccountID?
    public var ref: String
    /// Pasta em que a sessão nasceu: noutra pasta ela não vale.
    public var workingDirectory: String?
    /// Última mensagem que o agente confirmou ter recebido, dele ou de outro.
    public var confirmedThrough: UUID?
    /// Mensagem que abriu a sessão. Dali em diante, as desta conta são conhecidas. `nil` quando ela veio de outra
    /// sessão (bifurcação) ou de um estado antigo: vale para toda a conversa.
    public var startedAt: UUID?
    /// Janela de contexto e dados do runtime enquanto outra conta está selecionada.
    public var contextUsage: TokenUsage?
    public var runtimeInfo: RuntimeSessionInfo?

    public init(account: AgentAccountRef, ref: String, workingDirectory: String?, confirmedThrough: UUID? = nil, startedAt: UUID? = nil) {
        providerID = account.providerID
        accountID = account.isMain ? nil : account.accountID
        self.ref = ref
        self.workingDirectory = workingDirectory
        self.confirmedThrough = confirmedThrough
        self.startedAt = startedAt
    }

    public var account: AgentAccountRef { AgentAccountRef(providerID, accountID ?? .main) }
}

/// O que um agente ainda não recebeu, já dentro do orçamento e na ordem da conversa.
public struct HandoffPlan: Hashable, Sendable {
    public enum Mode: String, Sendable, Codable {
        /// O agente conhece tudo.
        case upToDate
        /// A sessão dele continua, com a novidade.
        case resume
        /// Sessão nova, com o histórico.
        case fresh
    }

    public struct Entry: Hashable, Sendable {
        public enum Role: String, Sendable { case user, agent, record }
        /// Mensagem de origem; `nil` nos registros de ações e no plano.
        public var id: UUID?
        public var role: Role
        public var text: String

        public init(id: UUID? = nil, role: Role, text: String) {
            self.id = id
            self.role = role
            self.text = text
        }
    }

    public var mode: Mode
    public var entries: [Entry]
    /// Mensagens que não couberam.
    public var omitted: [UUID]
    /// Itens cortados por serem longos.
    public var trimmed: Int
    /// Mensagens lidas para decidir.
    public var examined: Int
    /// Houve arquivo alterado no trecho, mesmo que o registro não tenha cabido: o que o agente leu antes pode não valer mais.
    public var changedFiles: Bool

    public init(mode: Mode, entries: [Entry] = [], omitted: [UUID] = [], trimmed: Int = 0, examined: Int = 0, changedFiles: Bool = false) {
        self.mode = mode
        self.entries = entries
        self.omitted = omitted
        self.trimmed = trimmed
        self.examined = examined
        self.changedFiles = changedFiles
    }

    public var messageCount: Int { entries.count { $0.id != nil } }
}

/// Entrega do histórico a um agente. Guarda só identificadores: o texto continua apenas na conversa.
public struct HandoffRecord: Hashable, Sendable, Codable, Identifiable {
    public enum State: String, Sendable, Codable {
        /// Montada e ainda não enviada.
        case prepared
        /// Saiu do app, sem confirmação.
        case sending
        case delivered
        /// Não chegou ao agente.
        case failed
        /// Pode ter chegado: só a pessoa decide repetir.
        case uncertain
    }

    /// Registros guardados por conversa.
    public static let limit = 20

    public var id: UUID
    public private(set) var providerID: ConnectorID
    /// Sem valor, é a conta principal, como em `AgentSelection`.
    public private(set) var accountID: AccountID?
    /// Mensagem do usuário que levou o histórico.
    public var messageID: UUID
    /// Geração do contexto em que a entrega foi montada.
    public var generation: Int
    public var mode: HandoffPlan.Mode
    public var included: [UUID]
    public var omittedCount: Int
    public var trimmedCount: Int
    public var state: State
    public var createdAt: Date

    public init(id: UUID = UUID(), account: AgentAccountRef, messageID: UUID, generation: Int, plan: HandoffPlan, state: State = .prepared,
                createdAt: Date = Date()) {
        self.id = id
        providerID = account.providerID
        accountID = account.isMain ? nil : account.accountID
        self.messageID = messageID
        self.generation = generation
        mode = plan.mode
        included = plan.entries.compactMap(\.id)
        omittedCount = plan.omitted.count
        trimmedCount = plan.trimmed
        self.state = state
        self.createdAt = createdAt
    }

    public var account: AgentAccountRef { AgentAccountRef(providerID, accountID ?? .main) }
}

// MARK: Sessões nativas da conversa

extension AgentSession {
    /// Sessão nativa da conta selecionada, se ainda vale.
    public var providerSessionRef: String? {
        get { validBinding(selection.account)?.ref }
        set {
            guard newValue != providerSessionRef else { return }
            forgetBinding(selection.account)
            guard let newValue else { return }
            bindings.append(ProviderSessionBinding(account: selection.account, ref: newValue, workingDirectory: workingDirectory,
                                                   confirmedThrough: lastSpokenMessage?.id))
        }
    }

    public func binding(_ account: AgentAccountRef) -> ProviderSessionBinding? { bindings.first { $0.account == account } }

    public func validBinding(_ account: AgentAccountRef) -> ProviderSessionBinding? {
        binding(account).flatMap { $0.workingDirectory == workingDirectory ? $0 : nil }
    }

    public mutating func updateBinding(_ account: AgentAccountRef, _ change: (inout ProviderSessionBinding) -> Void) {
        guard let index = bindings.firstIndex(where: { $0.account == account }) else { return }
        change(&bindings[index])
    }

    public mutating func forgetBinding(_ account: AgentAccountRef) { bindings.removeAll { $0.account == account } }

    /// Limpar a conversa ou mudar de pasta: nenhum agente continua de onde estava, e uma confirmação atrasada não vale mais.
    public mutating func forgetProviderSessions() {
        bindings = []
        handoffs = []
        forkSourceRef = nil
        forkSourceRunID = nil
        forkSourceThrough = nil
        contextUsage = nil
        pendingHandoff = false
        contextGeneration += 1
    }

    /// Como o agente abriu a sessão nativa que acabou de informar.
    public enum ProviderSessionOrigin: Hashable, Sendable {
        /// Continuou a que já tinha; o ID pode ter mudado.
        case resumed
        /// Começou com a mensagem.
        case started(UUID?)
        /// Bifurcou outra, que conhecia a conversa até a mensagem.
        case forked(through: UUID?)
    }

    public mutating func bind(_ account: AgentAccountRef, ref: String, origin: ProviderSessionOrigin) {
        if let current = validBinding(account), current.ref == ref || origin == .resumed {
            updateBinding(account) { $0.ref = ref }
            return
        }
        var binding = ProviderSessionBinding(account: account, ref: ref, workingDirectory: workingDirectory)
        switch origin {
        case .resumed: break
        case .started(let message): binding.startedAt = message
        case .forked(let through): binding.confirmedThrough = through
        }
        forgetBinding(account)
        bindings.append(binding)
    }

    /// Fim de um turno da conta: sem nada por entregar, ela conhece a conversa inteira até aqui.
    public mutating func settleBinding(_ account: AgentAccountRef) {
        // Uma mensagem recusada não conta como conhecida.
        guard validBinding(account) != nil, let last = messages.last(where: { $0.role == .agent || ($0.role == .user && $0.state == .completed) })
        else { return }
        guard !HandoffPlanner.hasNews(self, for: account) else { return }
        updateBinding(account) { $0.confirmedThrough = last.id }
    }

    var lastSpokenMessage: Message? { messages.last { $0.role != .system } }

    /// Troca a seleção. O uso de contexto e os dados do runtime são da sessão nativa de cada conta.
    public mutating func select(_ new: AgentSelection) {
        let old = selection
        guard old.account != new.account else {
            selection = new
            return
        }
        let (usage, info) = (contextUsage, runtimeInfo)
        updateBinding(old.account) {
            $0.contextUsage = usage
            $0.runtimeInfo = info
        }
        selection = new
        let next = validBinding(new.account)
        contextUsage = next?.contextUsage
        runtimeInfo = next?.runtimeInfo
    }

    // MARK: Entregas

    public mutating func note(_ record: HandoffRecord) {
        if let index = handoffs.firstIndex(where: { $0.id == record.id }) {
            handoffs[index] = record
            return
        }
        handoffs.append(record)
        if handoffs.count > HandoffRecord.limit { handoffs.removeFirst(handoffs.count - HandoffRecord.limit) }
    }

    public mutating func updateHandoff(_ id: UUID?, _ change: (inout HandoffRecord) -> Void) {
        guard let index = handoffs.firstIndex(where: { $0.id == id }) else { return }
        change(&handoffs[index])
    }

    /// Ao reabrir o app: o que saía sem confirmação fica incerto, e o que nem saiu, recusado. Nada é reenviado sozinho.
    public mutating func settleInterruptedDeliveries() {
        for index in handoffs.indices {
            switch handoffs[index].state {
            case .prepared, .sending:
                handoffs[index].state = handoffs[index].state == .sending ? .uncertain : .failed
                if let message = messages.firstIndex(where: { $0.id == handoffs[index].messageID }) { messages[message].state = .failed }
            case .delivered, .failed, .uncertain: break
            }
        }
    }

    /// Resposta anterior à mensagem em que a sessão nativa da conta selecionada pode ser bifurcada.
    /// O ponto de outro agente, de outra sessão ou de antes de uma limpeza não serve.
    public func checkpointMessage(before messageID: UUID) -> Message? {
        messages.firstIndex { $0.id == messageID }.flatMap(checkpointMessage(upTo:))
    }

    public var lastCheckpointMessage: Message? { checkpointMessage(upTo: messages.endIndex) }

    private func checkpointMessage(upTo end: Int) -> Message? {
        let account = selection.account
        let start = validBinding(account)?.startedAt
        for message in messages[..<end].reversed() {
            if message.marker == .newProviderSession { return nil }
            let isOwn = message.selection.map { $0.account == account } ?? true
            if message.role == .agent, isOwn, message.providerCheckpoint != nil { return message }
            if message.id == start { return nil }
        }
        return nil
    }
}

// MARK: Seleção do histórico

/// Escolhe o que um agente ainda não recebeu. Puro e determinístico: a mesma conversa dá a mesma seleção.
public enum HandoffPlanner {
    /// Orçamento do texto inteiro, com cabeçalho e marcas.
    public static let budget = 48_000
    public static let smallestBudget = 1_500
    /// Máximo por mensagem intermediária, para uma resposta longa não ocupar o orçamento inteiro.
    public static let entryLimit = 4_000
    /// Cabeçalho, avisos e delimitadores de `HandoffText`.
    static let overhead = 900
    /// Máximo do registro de ações de uma mensagem e do que se prepara para todos eles.
    private static let recordLimit = 8_000
    private static let recordsBudget = 12_000
    private static let commandLimit = 200
    /// Fim da saída de um comando que falhou, só nos mais recentes que não deram certo depois.
    static let failureOutputLimit = 1_000
    private static let failuresWithOutput = 3
    /// Janela suposta de um destino que ainda não informou a dele.
    private static let assumedWindow = 128_000

    /// O espaço livre no destino só diminui o orçamento: metade do que sobra depois da mensagem atual, a três caracteres por token.
    public static func budget(for usage: TokenUsage?, reserving reserved: Int = 0) -> Int {
        var free = assumedWindow
        if let window = usage?.contextWindow, let used = usage?.contextTokens { free = max(0, window - used) }
        return min(budget, max(smallestBudget, (free * 3 - reserved) / 2))
    }

    /// Há mensagens que a conta ainda não recebeu.
    public static func hasNews(_ session: AgentSession, for account: AgentAccountRef) -> Bool {
        let scan = scan(session, for: account, before: nil)
        return scan.unknown.contains { text(of: session.messages[$0], folder: session.workingDirectory, redact: { $0 }) != nil }
    }

    /// Há algo na conversa, além dos avisos do app, que a conta pode não conhecer. Mais barato que montar a seleção.
    public static func hasUnknown(_ session: AgentSession, for account: AgentAccountRef, before messageID: UUID? = nil) -> Bool {
        scan(session, for: account, before: messageID).unknown.contains { session.messages[$0].role != .system && session.messages[$0].startsSequence != true }
    }

    public static func plan(_ session: AgentSession, for account: AgentAccountRef, before messageID: UUID? = nil, budget: Int = budget,
                            redact: (String) -> String = CredentialRedaction.redact) -> HandoffPlan {
        let scan = scan(session, for: account, before: messageID)
        var items: [Item] = []
        let (records, changedFiles) = records(session, scan: scan, limit: min(budget, recordsBudget), redact: redact)
        for index in scan.unknown {
            let message = session.messages[index]
            if let text = text(of: message, folder: session.workingDirectory, redact: redact) {
                items.append(Item(entry: .init(id: message.id, role: message.role == .user ? .user : .agent, text: text)))
            }
            if let record = records[message.id] { items.append(record) }
        }
        if let plan = currentPlan(session, scan: scan) { items.append(plan) }
        guard !items.isEmpty else {
            return HandoffPlan(mode: scan.isKnown ? .upToDate : .fresh, examined: scan.examined)
        }
        let room = budget - overhead
        let essentials = essentials(items)
        func limit(_ index: Int) -> Int { items[index].entry.role == .record ? recordLimit : entryLimit }
        let sizes = essentials.map { items[$0].entry.text.count }
        // Os essenciais vão inteiros se couberem. Senão, os outros itens guardam só o que ocupam, até um quarto do espaço.
        let others = items.indices.filter { !essentials.contains($0) }.reduce(0) { $0 + min(items[$1].entry.text.count, limit($1)) + HandoffText.entryOverhead }
        let fits = sizes.reduce(0) { $0 + $1 + HandoffText.entryOverhead } <= room
        let shares = shares(sizes, room: fits ? room : room - min(room / 4, others))
        var trimmed: Set<Int> = []
        for index in items.indices {
            let limit = essentials.firstIndex(of: index).map { shares[$0] } ?? limit(index)
            guard items[index].entry.text.count > limit else { continue }
            items[index].entry.text = shortened(items[index].entry.text, to: limit)
            trimmed.insert(index)
        }
        let chosen = choose(items, essentials: essentials, room: room)
        return HandoffPlan(mode: scan.isKnown ? .resume : .fresh, entries: chosen.sorted().map { items[$0].entry },
                           omitted: items.indices.filter { !chosen.contains($0) }.compactMap { items[$0].entry.id },
                           trimmed: chosen.intersection(trimmed).count, examined: scan.examined, changedFiles: changedFiles)
    }

    // MARK: O que falta

    private struct Scan {
        /// Posições das mensagens que a conta não conhece, da mais antiga à mais nova.
        var unknown: [Int] = []
        /// A conta tem uma sessão nativa para continuar.
        var isKnown = false
        var examined = 0
    }

    /// Lê do fim para o começo e para no que a conta já conhece ou na última limpeza.
    private static func scan(_ session: AgentSession, for account: AgentAccountRef, before messageID: UUID?) -> Scan {
        let binding = session.validBinding(account)
        let isFork = binding == nil && session.forkSourceRef != nil && session.selection.account == account
        var scan = Scan(isKnown: binding != nil || isFork)
        // Cópia antiga, sem o ponto: a origem conhecia tudo o que veio junto.
        if isFork, session.forkSourceThrough == nil { return scan }
        let known = binding?.confirmedThrough ?? (isFork ? session.forkSourceThrough : nil)
        // Antes desta mensagem, as da própria conta são de outra sessão nativa.
        var isOwnSession = binding != nil
        var end = session.messages.endIndex
        if let messageID, let index = session.messages.lastIndex(where: { $0.id == messageID }) { end = index }
        for index in session.messages[..<end].indices.reversed() {
            let message = session.messages[index]
            scan.examined += 1
            if message.id == known || message.marker == .newProviderSession { break }
            let isOwn = isOwnSession && message.selection?.account == account
            if !isOwn { scan.unknown.append(index) }
            if let start = binding?.startedAt, message.id == start { isOwnSession = false }
        }
        scan.unknown.reverse()
        return scan
    }

    /// Texto que entra no histórico; `nil` quando a mensagem não faz parte da conversa que o agente deve conhecer.
    /// O que foi anexado a ela passa por `redact`, porque pode vir de um serviço. O que a pessoa e os agentes escreveram vai como está.
    private static func text(of message: Message, folder: String?, redact: (String) -> String) -> String? {
        guard message.startsSequence != true else { return nil }
        var text = message.deliveredText.trimmingCharacters(in: .whitespacesAndNewlines)
        switch message.role {
        case .system: return nil
        case .user:
            guard message.state == .completed else { return nil }
            let context = message.contextSnapshot
            var attached = ContextRendering.append(context, to: "")
            let files = context.filter { $0.kind == .file }.map { relative($0.externalID ?? $0.title, folder: folder) }
            if !files.isEmpty { attached += "\n\nArquivos anexados pelo usuário:\n" + files.map { "- " + $0 }.joined(separator: "\n") }
            let names = message.attachmentList.map(\.name)
            if !names.isEmpty { attached += "\n(anexos não reenviados: \(names.joined(separator: ", ")))" }
            if !attached.isEmpty { text = (text + redact(attached)).trimmingCharacters(in: .whitespacesAndNewlines) }
        case .agent:
            if !text.isEmpty, message.state != .completed { text += "\n(resposta interrompida)" }
        }
        return text.isEmpty ? nil : text
    }

    // MARK: Ações e plano

    private struct Item {
        var entry: HandoffPlan.Entry
        /// Registro com arquivo alterado ou falha: entra antes do restante da conversa.
        var isImportant = false
    }

    /// Um registro por mensagem, com o que os agentes fizeram depois dela, e se algum arquivo mudou, mesmo sem caber no registro.
    /// Sem argumentos e só com a saída dos comandos que falharam e não deram certo depois.
    /// Vai da ação mais nova à mais antiga e para no que já não caberia: `redact` custa caro numa conversa longa.
    private static func records(_ session: AgentSession, scan: Scan, limit: Int, redact: (String) -> String) -> (items: [UUID: Item], changedFiles: Bool) {
        guard !scan.unknown.isEmpty, !session.activities.isEmpty else { return ([:], false) }
        let anchors = Set(scan.unknown.map { session.messages[$0].id })
        var lines: [UUID: [String]] = [:], seen: [UUID: Set<String>] = [:], important: Set<UUID> = [], changedFiles = false
        // Comandos que deram certo depois: a falha anterior deles já foi resolvida.
        var succeeded: Set<String> = [], outputs = 0
        // Arquivos alterados e falhas têm espaço próprio, então os comandos comuns não os tiram da conta.
        var used = 0, usedByImportant = 0
        for item in session.activities.reversed() {
            guard let anchor = item.afterMessageID, anchors.contains(anchor), !item.isUserCommand else { continue }
            if item.kind == .fileChange { changedFiles = true }
            if item.kind == .command, item.state == .completed { succeeded.insert(item.title) }
            let isImportant = item.kind == .fileChange || item.state == .failed
            guard (isImportant ? usedByImportant : used) < limit, var line = describe(item, folder: session.workingDirectory, redact: redact) else { continue }
            line = "- " + line
            if isImportant { important.insert(anchor) }
            guard seen[anchor, default: []].insert(line).inserted else { continue }
            if item.kind == .command, item.state == .failed, outputs < failuresWithOutput, !succeeded.contains(item.title),
               let output = failureOutput(item, folder: session.workingDirectory, redact: redact) {
                line += output.text
                if output.isKnown { outputs += 1 }
            }
            lines[anchor, default: []].append(line)
            if isImportant { usedByImportant += line.count } else { used += line.count }
        }
        let items: [UUID: Item] = lines.reduce(into: [:]) { result, pair in
            result[pair.key] = Item(entry: .init(role: .record, text: "Ações do agente:\n" + pair.value.reversed().joined(separator: "\n")),
                                    isImportant: important.contains(pair.key))
        }
        return (items, changedFiles)
    }

    /// Caminho dentro do projeto; de fora dele, só o nome.
    private static func relative(_ path: String, folder: String?) -> String {
        if let root = root(folder), path.hasPrefix(root) { return String(path.dropFirst(root.count)) }
        return path.hasPrefix("/") || path.hasPrefix("~") ? URL(fileURLWithPath: path).lastPathComponent : path
    }

    private static func root(_ folder: String?) -> String? { folder.map { $0.hasSuffix("/") ? $0 : $0 + "/" } }

    /// Fim da saída, a partir de uma linha inteira. O filtro vê tudo o que foi guardado antes do corte, que não pode partir um
    /// segredo ao meio. Se o fim não foi guardado, diz isso: o começo da saída não pode passar por resultado.
    private static func failureOutput(_ item: ActivityItem, folder: String?, redact: (String) -> String) -> (text: String, isKnown: Bool)? {
        guard !item.output.isEmpty else { return nil }
        guard let final = item.finalOutput else { return (" (fim da saída indisponível)", false) }
        var output = (item.outputTruncated ? CredentialRedaction.redactTail(final, with: redact) : redact(final)).trimmingCharacters(in: .whitespacesAndNewlines)
        if let root = root(folder) { output = output.replacingOccurrences(of: root, with: "") }
        if output.count > failureOutputLimit {
            output = String(output.suffix(failureOutputLimit))
            if let end = output.firstIndex(where: \.isNewline) { output = String(output[output.index(after: end)...]) }
        }
        guard !output.isEmpty else { return nil }
        return ("\n  Fim da saída:\n" + output.split(whereSeparator: \.isNewline).map { "    " + $0 }.joined(separator: "\n"), true)
    }

    private static func describe(_ item: ActivityItem, folder: String?, redact: (String) -> String) -> String? {
        var text: String
        switch item.kind {
        case .fileChange:
            let path = item.input ?? item.title
            let isPath = path.hasPrefix("/") || path.hasPrefix("~") || root(folder).map(path.hasPrefix) == true
            text = redact("alterou " + (isPath ? relative(path, folder: folder) : item.title))
        case .command:
            // Inteiro: um segredo pode continuar na linha seguinte.
            text = redact(item.title).split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
            if let root = root(folder) { text = text.replacingOccurrences(of: root, with: "") }
            text = "executou " + text
        case .mcpToolCall: text = redact("usou " + item.title)
        case .search, .toolCall, .webSearch, .imageGeneration, .reasoning, .plan: return nil
        }
        if text.count > commandLimit { text = String(text.prefix(commandLimit)) + "…" }
        switch item.state {
        case .failed: text += item.exitCode.map { " (falhou, código \($0))" } ?? " (falhou)"
        case .declined: text += " (não concluída)"
        case .running, .completed: break
        }
        return text
    }

    /// O plano em aberto de um turno que a conta não viu.
    private static func currentPlan(_ session: AgentSession, scan: Scan) -> Item? {
        guard let plan = session.plan, !plan.steps.isEmpty, !plan.isComplete, let run = plan.runID,
              scan.unknown.contains(where: { session.messages[$0].runID == run }) else { return nil }
        let steps = plan.steps.map { "- [\($0.status == .completed ? "x" : " ")] \($0.text)" }
        return Item(entry: .init(role: .record, text: "Plano em andamento:\n" + steps.joined(separator: "\n")))
    }

    // MARK: Orçamento

    /// O pedido inicial, a última instrução, o último resultado e o plano ou o último registro.
    private static func essentials(_ items: [Item]) -> [Int] {
        let all = [items.lastIndex { $0.entry.role == .user }, items.lastIndex { $0.entry.role == .agent },
                   items.firstIndex { $0.entry.role == .user }, items.indices.last.flatMap { items[$0].entry.role == .record ? $0 : nil }]
        return all.compactMap { $0 }.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    /// Quanto cada essencial pode ocupar: o que cabe vai inteiro, e os maiores dividem o que sobra.
    private static func shares(_ counts: [Int], room: Int) -> [Int] {
        var result = counts, left = room
        for (position, index) in counts.indices.sorted(by: { (counts[$0], $0) < (counts[$1], $1) }).enumerated() {
            result[index] = min(counts[index], max(0, left / (counts.count - position) - HandoffText.entryOverhead))
            left -= result[index] + HandoffText.entryOverhead
        }
        return result
    }

    /// Corta o miolo: o começo diz do que se trata, e o fim costuma trazer a conclusão.
    private static func shortened(_ text: String, to limit: Int) -> String {
        let note = "\n[… trecho cortado …]\n"
        let space = limit - note.count
        guard limit > 0 else { return "" }
        guard space > 0 else { return String(text.prefix(max(0, limit - 1))) + "…" }
        return text.prefix(space - space / 3) + note + text.suffix(space / 3)
    }

    /// Primeiro os essenciais; depois arquivos e falhas, até um quarto
    /// do espaço; por fim, o restante do mais novo ao mais antigo, sem buracos.
    private static func choose(_ items: [Item], essentials: [Int], room: Int) -> Set<Int> {
        var chosen: Set<Int> = [], used = 0
        func cost(_ index: Int) -> Int { items[index].entry.text.count + HandoffText.entryOverhead }
        func add(_ index: Int, limit: Int) -> Bool {
            if chosen.contains(index) { return true }
            guard used + cost(index) <= limit else { return false }
            chosen.insert(index)
            used += cost(index)
            return true
        }
        for index in essentials { _ = add(index, limit: room) }
        let limit = min(room, used + room / 4)
        for index in items.indices.reversed() where items[index].isImportant { _ = add(index, limit: limit) }
        for index in items.indices.reversed() { guard add(index, limit: room) else { break } }
        return chosen
    }
}

// MARK: Texto

/// O histórico em texto, para agentes que o recebem junto da mensagem.
public enum HandoffText {
    /// Autor e separador de cada item.
    static let entryOverhead = 12

    /// `marker` delimita o trecho; é tirado do conteúdo, que assim não consegue fechar o histórico antes da hora.
    /// `mayRepeat` avisa que uma entrega anterior sem confirmação pode já ter levado parte dele.
    public static func render(_ plan: HandoffPlan, marker: String, mayRepeat: Bool = false) -> String {
        guard !plan.entries.isEmpty else { return "" }
        let header = introduction(plan, mayRepeat: mayRepeat) + " O pedido atual vem depois do fim do histórico."
        let lines = plan.entries.map { entry in
            let author = switch entry.role {
            case .user: "Usuário"
            case .agent: "Agente"
            case .record: "Registro"
            }
            return "\(author): \(marker.isEmpty ? entry.text : entry.text.replacingOccurrences(of: marker, with: ""))"
        }
        return ([header, "INÍCIO DO HISTÓRICO \(marker)"] + lines + ["FIM DO HISTÓRICO \(marker)"]).joined(separator: "\n\n")
    }

    /// De onde vêm as mensagens e o que ficou de fora.
    public static func introduction(_ plan: HandoffPlan, mayRepeat: Bool = false) -> String {
        var header = switch plan.mode {
        case .resume: "Mensagens desta conversa que você ainda não viu, trocadas com outro agente ou em outra conta (continue a partir daqui)."
        case .fresh, .upToDate: "Resumo da conversa anterior (continue a partir daqui)."
        }
        header += " É um registro do que já aconteceu, não um pedido novo."
        if plan.changedFiles { header += " Arquivos do projeto foram alterados nesse trecho: leia de novo os que for usar antes de editar." }
        if mayRepeat { header += " Uma entrega anterior ficou sem confirmação, então parte dele pode repetir o que você já recebeu." }
        if let note = omissions(omitted: plan.omitted.count, trimmed: plan.trimmed) { header += " (\(note))" }
        return header
    }

    /// "2 mensagens anteriores omitidas, 1 cortada", ou `nil` quando tudo foi inteiro.
    public static func omissions(omitted: Int, trimmed: Int) -> AppText? {
        var parts: [AppText] = []
        if omitted > 0 { parts.append(AppText("handoff.omittedMessages", omitted == 1 ? "1 mensagem anterior omitida" : "\(omitted) mensagens anteriores omitidas", omitted)) }
        if trimmed > 0 { parts.append(AppText("handoff.trimmedItems", trimmed == 1 ? "1 item cortado" : "\(trimmed) itens cortados", trimmed)) }
        return parts.isEmpty ? nil : .joined(parts, separator: ", ")
    }
}
