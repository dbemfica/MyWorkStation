import Foundation
import Domain

/// O que o usuário pediu num turno, para montar o pedido de novo se a sessão nativa do agente não existir mais.
struct PreparedTurn {
    let userMessageID: UUID
    let selection: AgentSelection
    let text: String
    let context: [ContextItem]
    let attachments: [Attachment]
    let mode: PermissionMode
    var command: AgentCommand?
    var approvedPlan: String?
    var card: RefinementCard?
    /// Comando do agente (`/review`): com texto na frente, deixaria de ser comando. O histórico vai na mensagem seguinte.
    var defersHistory = false
    var refines = false

    /// Tamanho aproximado do que vai além do histórico, em caracteres.
    var size: Int {
        let attached = attachments.reduce(0) { $0 + ($1.kind == .image ? Self.imageSize : $1.text?.count ?? $1.byteCount) }
        let instructions = card.map { RefinementInstructions.start(card: $0).count } ?? 0
        return ContextRendering.append(context, to: text).count + (approvedPlan?.count ?? 0) + attached + instructions
    }

    /// Uma imagem custa perto de 1.500 tokens.
    private static let imageSize = 4_500
}

/// Turno do usuário em andamento, do lado do contexto: de onde veio a sessão nativa e o que já se sabe da entrega.
struct TurnDelivery {
    let userMessageID: UUID
    let account: AgentAccountRef
    let generation: Int
    var origin: AgentSession.ProviderSessionOrigin
    /// Registro do histórico que vai com a mensagem; `nil` quando ela vai sozinha.
    var recordID: UUID?
    /// O pedido saiu do app: sem confirmação, não dá para saber se chegou.
    var wasSent = false
    var historyArrived = false
    var wasReceived = false
    var wasRejected = false
    /// Já houve uma segunda tentativa, numa sessão nova.
    var restarted = false
}

/// Troca de agente ou de conta: o que cada um ainda não recebeu, a entrega e a confirmação.
extension SessionsController {
    static let handoffPrefix = "Agente trocado:"
    static let accountPrefix = "Conta trocada:"

    private static func isSwitchNotice(_ message: Message) -> Bool {
        message.role == .system && [handoffPrefix, accountPrefix].contains { message.text.hasPrefix($0) }
    }

    // MARK: Escolha do agente

    /// Prepara a conversa para o agente recém-escolhido e deixa um aviso só, com o que vai acontecer no próximo turno.
    func prepareHandoff(_ s: inout AgentSession, from previous: AgentAccountRef) {
        let account = s.selection.account
        s.forkSourceRef = nil
        s.forkSourceRunID = nil
        s.forkSourceThrough = nil
        s.promptSuggestion = nil
        s.backgroundWork = nil
        // Nada foi enviado desde a última troca: o aviso dela dá lugar ao desta.
        let replaces = s.messages.last.map(Self.isSwitchNotice) ?? false
        if replaces { s.messages.removeLast() }
        // Vale a conta do último envio: passar por outro agente sem enviar nada não conta.
        let origin = s.messages.last { $0.role != .system && $0.selection != nil }?.selection?.account ?? previous
        let changesAccount = origin.providerID == account.providerID && origin != account
        let suffix = accountSuffix(account)
        if s.validBinding(account) != nil {
            let hasNews = HandoffPlanner.hasNews(s, for: account)
            s.pendingHandoff = hasNews || isRunning(s.id)
            // Foi e voltou sem enviar nada: a conversa está como antes.
            if !s.pendingHandoff, replaces { return }
            if changesAccount {
                let news = s.pendingHandoff ? AppText("handoff.accountOnlyNews", " e leva só o que ela ainda não viu") : .verbatim("")
                s.messages.append(Message(notice: AppText("handoff.accountResumesNext", "\(Self.accountPrefix) o próximo turno retoma a sessão que esta conta já tinha aqui\(news)\(suffix).", news, suffix)))
                return
            }
            let news = s.pendingHandoff ? AppText("handoff.onlyNews", " e leva só o que ele ainda não viu") : .verbatim("")
            s.messages.append(Message(notice: AppText("handoff.resumesNext", "\(Self.handoffPrefix) o próximo turno retoma a conversa que este agente já tinha aqui\(news)\(suffix).", news, suffix)))
            return
        }
        let spoken = s.messages.reversed().prefix { $0.marker != .newProviderSession }.contains { $0.role != .system }
        s.pendingHandoff = spoken
        guard spoken || s.messages.contains(where: { $0.role != .system }) else { return }
        if changesAccount {
            s.messages.append(Message(notice: spoken
                ? AppText("handoff.accountSummaryNext", "\(Self.accountPrefix) o próximo turno começa outra sessão, com um resumo do histórico\(suffix).", suffix)
                : AppText("handoff.accountFreshNext", "\(Self.accountPrefix) o próximo turno começa uma conversa nova\(suffix).", suffix)))
            return
        }
        s.messages.append(Message(notice: spoken
            ? AppText("handoff.summaryNext", "\(Self.handoffPrefix) o próximo turno leva um resumo do histórico para o novo agente\(suffix).", suffix)
            : AppText("handoff.freshNext", "\(Self.handoffPrefix) o próximo turno começa uma conversa nova\(suffix).", suffix)))
    }

    // MARK: Pedido

    /// O turno pode levar histórico. Os comandos o deixam para a mensagem seguinte.
    func carriesHistory(_ s: AgentSession, for turn: PreparedTurn) -> Bool {
        let account = turn.selection.account
        guard turn.command == nil, !turn.defersHistory, continues(s, for: turn) || s.pendingHandoff || s.selection.account != account else { return false }
        return HandoffPlanner.hasUnknown(s, for: account, before: turn.userMessageID)
    }

    private func continues(_ s: AgentSession, for turn: PreparedTurn) -> Bool {
        let account = turn.selection.account
        return s.validBinding(account) != nil || (s.selection.account == account && s.forkSourceRef != nil)
    }

    /// Para o turno que vai sem histórico.
    func emptyPlan(_ s: AgentSession, for turn: PreparedTurn) -> HandoffPlan { HandoffPlan(mode: continues(s, for: turn) ? .upToDate : .fresh) }

    /// Histórico que o agente do turno ainda não tem, montado sobre uma cópia da conversa.
    private func handoffPlan(_ s: AgentSession, for turn: PreparedTurn) async -> HandoffPlan {
        guard carriesHistory(s, for: turn) else { return emptyPlan(s, for: turn) }
        let account = turn.selection.account
        let usage = continues(s, for: turn) ? (s.selection.account == account ? s.contextUsage : s.validBinding(account)?.contextUsage) : nil
        return await Self.plan(s, for: turn, usage: usage, redact: historyRedactor)
    }

    /// Fora da thread principal: o filtro das saídas e a leitura da conversa crescem com o conteúdo.
    @concurrent private nonisolated static func plan(_ s: AgentSession, for turn: PreparedTurn, usage: TokenUsage?,
                                                     redact: @Sendable (String) -> String) async -> HandoffPlan {
        HandoffPlanner.plan(s, for: turn.selection.account, before: turn.userMessageID,
                            budget: HandoffPlanner.budget(for: usage, reserving: turn.size), redact: redact)
    }

    /// Monta o pedido com o histórico e registra a entrega. `source` é a conversa no momento do envio: trocar de agente
    /// durante o preparo vale para o turno seguinte. Devolve `nil` se a conversa foi interrompida, excluída ou limpa nesse meio-tempo.
    func prepareRequest(_ id: SessionID, _ turn: PreparedTurn, from source: AgentSession, restarted: Bool = false) async -> AgentTurnRequest? {
        let plan = await handoffPlan(source, for: turn)
        guard !Task.isCancelled, !isCancelPending(id), let current = session(id), current.contextGeneration == source.contextGeneration,
              current.messages.contains(where: { $0.id == turn.userMessageID }) else { return nil }
        let request = makeRequest(source, turn, plan: plan)
        mutate(id) { beginDelivery(&$0, turn, from: source, plan: plan, request: request, restarted: restarted) }
        return request
    }

    func makeRequest(_ s: AgentSession, _ turn: PreparedTurn, plan: HandoffPlan) -> AgentTurnRequest {
        let account = turn.selection.account
        var message = turn.text
        if let approved = turn.approvedPlan { message += "\n\n" + approved }
        if turn.refines, turn.command == nil,
           let instructions = turn.card.map({ RefinementInstructions.start(card: $0) }) ?? refinementInstructions(s, plan: plan) {
            message += "\n\n" + instructions
        }
        let ref = s.validBinding(account)?.ref
        let forks = ref == nil && s.selection.account == account
        var request = AgentTurnRequest(sessionID: s.id, providerSessionRef: ref, text: message, selection: turn.selection, context: turn.context,
                                       workingDirectory: s.workingDirectory, permissionMode: turn.mode, command: turn.command,
                                       forkFromRef: forks ? s.forkSourceRef : nil, forkThroughRunID: forks ? s.forkSourceRunID : nil)
        if !plan.entries.isEmpty {
            // Uma entrega sem confirmação pode já ter levado parte disto.
            let mayRepeat = s.handoffs.last { $0.account == account && $0.generation == s.contextGeneration }?.state == .uncertain
            let history = HandoffText.render(plan, marker: RefinementInstructions.marker(), mayRepeat: mayRepeat)
            request.text = history + "\n\n---\n\n" + message
            request.history = AgentHistory(plan: plan, mayRepeat: mayRepeat, message: message)
        }
        request.attachments = turn.attachments
        request.isPlanning = s.isPlanning
        request.refusesEdits = turn.refines
        request.reportsDelivery = true
        return request
    }

    /// Guarda de onde veio a sessão nativa e registra o histórico que vai junto.
    func beginDelivery(_ s: inout AgentSession, _ turn: PreparedTurn, from source: AgentSession, plan: HandoffPlan, request: AgentTurnRequest,
                       restarted: Bool = false) {
        let origin: AgentSession.ProviderSessionOrigin
        if request.providerSessionRef != nil {
            origin = .resumed
        } else if request.forkFromRef != nil {
            let copied = source.messages.last { $0.role != .system && $0.id != turn.userMessageID }?.id
            origin = .forked(through: source.forkSourceThrough ?? copied)
        } else {
            origin = .started(turn.userMessageID)
        }
        var delivery = TurnDelivery(userMessageID: turn.userMessageID, account: turn.selection.account, generation: s.contextGeneration, origin: origin)
        delivery.restarted = restarted
        if !plan.entries.isEmpty {
            let record = HandoffRecord(account: turn.selection.account, messageID: turn.userMessageID, generation: s.contextGeneration, plan: plan)
            s.note(record)
            delivery.recordID = record.id
        }
        deliveries[s.id] = delivery
    }

    /// Registra no disco que o histórico vai sair. Sem esse registro, uma queda do app esconderia o envio: nada é mandado.
    func recordBeforeSending(_ id: SessionID) async -> NormalizedError? {
        guard let commitState, let record = deliveries[id]?.recordID else { return nil }
        mutate(id) { $0.updateHandoff(record) { $0.state = .sending } }
        guard await !commitState() else { return nil }
        return NormalizedError(code: "handoff-not-saved", message: AppText("core.couldntSaveTheConversationBeforePassing", "Não foi possível salvar a conversa antes de levar o histórico ao agente. Nada foi enviado."),
                               recovery: AppText("core.checkYourDiskSpaceAndSend", "Confira o espaço em disco e envie de novo."))
    }

    /// A sessão nativa não existe mais: abre outra na mesma conta, com o histórico, uma única vez.
    /// Devolve `nil` quando não há o que refazer; o turno já terminou com o motivo.
    func requestAfterRefusal(_ id: SessionID, _ turn: PreparedTurn, finish: (AgentEvent) -> Void) async -> AgentTurnRequest? {
        guard let delivery = deliveries[id], delivery.userMessageID == turn.userMessageID else { return nil }
        let account = turn.selection.account
        mutate(id) { s in
            s.updateHandoff(delivery.recordID) { $0.state = .failed }
            s.forgetBinding(account)
            guard s.selection.account == account else { return }
            s.forkSourceRef = nil
            s.forkSourceRunID = nil
            s.forkSourceThrough = nil
            s.contextUsage = nil
            s.pendingHandoff = true
        }
        if takePendingCancel(id) {
            finish(.cancelled)
            return nil
        }
        guard !delivery.restarted, turn.command == nil else {
            finish(.failed(NormalizedError(code: "resume-refused", message: AppText("core.theAgentNoLongerHasThe", "O agente não tem mais a conversa anterior."),
                                           recovery: AppText("core.sendAMessageToStartAnother", "Envie uma mensagem para começar outra com o histórico daqui."))))
            return nil
        }
        let notice = Message(notice: AppText("core.theAgentNoLongerHasThePrevious", "O agente não tem mais a conversa anterior. Este turno começou outra\(accountSuffix(account)), com o histórico daqui.", accountSuffix(account)))
        mutate(id) { s in s.messages.insert(notice, at: s.messages.firstIndex { $0.id == turn.userMessageID } ?? s.messages.endIndex) }
        guard let source = session(id) else { return nil }
        guard let request = await prepareRequest(id, turn, from: source, restarted: true) else {
            _ = takePendingCancel(id)
            finish(.cancelled)
            return nil
        }
        if let failure = await recordBeforeSending(id) {
            finish(.failed(failure))
            return nil
        }
        return request
    }

    // MARK: Confirmação

    /// O agente informou a sessão nativa: ela é da conta do turno, mesmo que a conversa já aponte para outra.
    func noteProviderSession(_ s: inout AgentSession, ref: String?, userMessageID: UUID, account: AgentAccountRef) {
        guard let ref else { return }
        guard let delivery = deliveries[s.id], delivery.userMessageID == userMessageID else {
            // Turno do próprio agente: só continua uma sessão que ainda vale, nunca traz de volta a que foi limpa.
            if s.validBinding(account) != nil { s.bind(account, ref: ref, origin: .resumed) }
            return
        }
        guard delivery.generation == s.contextGeneration else { return }
        s.bind(account, ref: ref, origin: delivery.origin)
        guard s.selection.account == account else { return }
        s.forkSourceRef = nil
        s.forkSourceRunID = nil
        s.forkSourceThrough = nil
    }

    func noteDelivery(_ s: inout AgentSession, _ step: AgentDelivery, userMessageID: UUID) {
        guard var delivery = deliveries[s.id], delivery.userMessageID == userMessageID else { return }
        defer { deliveries[s.id] = delivery }
        switch step {
        case .sending:
            delivery.wasSent = true
            s.updateHandoff(delivery.recordID) { if $0.state == .prepared { $0.state = .sending } }
        case .historyInjected:
            guard !delivery.historyArrived else { return }
            delivery.historyArrived = true
            // O pedido ainda não foi: só o que veio antes dele é conhecido.
            let before = s.messages.firstIndex { $0.id == userMessageID }.flatMap { end in s.messages[..<end].last { $0.role != .system }?.id }
            confirm(&s, delivery, through: before)
        case .received:
            guard !delivery.wasReceived else { return }
            delivery.wasReceived = true
            let hadHistory = delivery.historyArrived
            delivery.historyArrived = true
            confirm(&s, delivery, through: userMessageID, announces: !hadHistory)
        case .rejected:
            delivery.wasRejected = true
        case .resumeRefused:
            break // Tratado antes de chegar à sessão, em `requestAfterRefusal`.
        }
    }

    private func confirm(_ s: inout AgentSession, _ delivery: TurnDelivery, through messageID: UUID?, announces: Bool = true) {
        guard delivery.generation == s.contextGeneration else { return }
        // Sem histórico no turno, uma novidade adiada por um comando continua pendente.
        if delivery.recordID != nil { s.updateBinding(delivery.account) { $0.confirmedThrough = messageID } }
        s.updateHandoff(delivery.recordID) { $0.state = .delivered }
        if announces, let record = s.handoffs.first(where: { $0.id == delivery.recordID }) { announce(&s, record) }
        refreshPendingHandoff(&s)
    }

    /// Troca o aviso da ida pelo resultado: quem recebeu e quanto. Sem aviso, só uma omissão merece um.
    private func announce(_ s: inout AgentSession, _ record: HandoffRecord) {
        guard let index = s.messages.firstIndex(where: { $0.id == record.messageID }) else { return }
        // Entre o aviso e a mensagem pode haver outra nota, como a da sessão que não existe mais.
        let notes = s.messages[..<index].indices.reversed().prefix { s.messages[$0].role == .system }
        let notice = notes.first { Self.isSwitchNotice(s.messages[$0]) }
        let name = agentName(record.account.providerID).map { AppText.verbatim($0) }
            ?? (notice == nil ? AppText("handoff.theAgentStart", "O agente") : AppText("handoff.theAgent", "o agente"))
        let included = record.included.count
        let count = AppText("handoff.messageCount", included == 1 ? "1 mensagem" : "\(included) mensagens", included)
        let omissions = HandoffText.omissions(omitted: record.omittedCount, trimmed: record.trimmedCount)
            .map { AppText("handoff.omissions", " (\($0))", $0) }
        let omitted = omissions ?? .verbatim(""), account = accountSuffix(record.account)
        let text = record.mode == .resume
            ? AppText("handoff.resumed", "\(name) retomou a conversa que já tinha aqui e recebeu \(count) do que ainda não tinha visto\(omitted)\(account).", name, count, omitted, account)
            : AppText("handoff.received", "\(name) recebeu \(count) do histórico\(omitted)\(account).", name, count, omitted, account)
        if let notice {
            s.messages[notice].replaceNotice(s.messages[notice].text.hasPrefix(Self.accountPrefix)
                ? AppText("handoff.accountSwitched", "\(Self.accountPrefix) \(text)", text)
                : AppText("handoff.switched", "\(Self.handoffPrefix) \(text)", text))
        } else if omissions != nil {
            s.messages.insert(Message(notice: text), at: index)
        }
    }

    /// Fim do turno sem a confirmação: o que não saiu foi recusado; o que saiu pode ter chegado, e só a pessoa decide repetir.
    /// Devolve `true` quando a mensagem do usuário não foi recebida ou não se sabe.
    func closeDelivery(_ s: inout AgentSession, userMessageID: UUID, accepted: Bool, cancelled: Bool) -> Bool {
        guard let delivery = deliveries[s.id], delivery.userMessageID == userMessageID, !delivery.wasReceived else { return false }
        if delivery.wasRejected { 
            if !delivery.historyArrived { s.updateHandoff(delivery.recordID) { $0.state = .failed } }
            return true
        }
        guard delivery.recordID != nil else { return false }
        // Um runtime que não informa a entrega confirma ao aceitar que o pedido saiu.
        guard delivery.wasSent || accepted else {
            s.updateHandoff(delivery.recordID) { $0.state = .failed }
            return false
        }
        if !delivery.historyArrived { s.updateHandoff(delivery.recordID) { $0.state = .uncertain } }
        guard !cancelled else { return false }
        s.messages.append(Message(notice: AppText("core.theAgentDidntConfirmThatIt", "O agente não confirmou o recebimento desta mensagem. Nada foi reenviado: ao tentar novamente, ele pode receber parte da conversa outra vez.")))
        return true
    }

    /// Fim de qualquer turno da conta, também os que ela começou sozinha.
    func settleHandoff(_ s: inout AgentSession, account: AgentAccountRef?) {
        if let account { s.settleBinding(account) }
        refreshPendingHandoff(&s)
    }

    func refreshPendingHandoff(_ s: inout AgentSession) {
        let account = s.selection.account
        if s.validBinding(account) != nil { s.pendingHandoff = HandoffPlanner.hasNews(s, for: account) }
    }

    // MARK: Pontos de retorno

    /// Até onde a sessão nativa conhecia a conversa num ponto de retorno: com algo ainda por entregar, só até a última confirmação.
    func knownThrough(_ point: UUID, in s: AgentSession) -> UUID? {
        let account = s.selection.account
        guard let binding = s.validBinding(account), HandoffPlanner.hasNews(s, for: account) else { return point }
        let order = s.messages.map(\.id)
        guard let confirmed = binding.confirmedThrough, let a = order.firstIndex(of: confirmed), let b = order.firstIndex(of: point) else { return nil }
        return order[min(a, b)]
    }

    /// De onde a cópia da conversa até `last` pode bifurcar a sessão nativa da conta selecionada, e até onde ela a conhece.
    func forkPoint(_ s: AgentSession, through last: Int) -> (ref: String, checkpoint: String?, known: UUID)? {
        let account = s.selection.account
        guard let binding = s.validBinding(account) else { return nil }
        let message = s.messages[last]
        func isOwn(_ m: Message) -> Bool { m.selection.map { $0.account == account } ?? true }
        let next = s.messages.indices.contains(last + 1) ? s.checkpointMessage(before: s.messages[last + 1].id) : s.lastCheckpointMessage
        if isOwn(message), message.providerCheckpoint != nil, next?.id == message.id, let known = knownThrough(message.id, in: s) {
            return (binding.ref, message.providerCheckpoint, known)
        }
        // Sem ponto de retorno, o provedor copia a sessão inteira, inclusive as respostas posteriores a esta.
        if !s.messages[(last + 1)...].contains(where: { $0.role == .agent && $0.state == .completed && isOwn($0) }), let confirmed = binding.confirmedThrough {
            if s.messages[...last].contains(where: { $0.id == confirmed }) { return (binding.ref, nil, confirmed) }
            if isOwn(message) { return (binding.ref, nil, message.id) }
        }
        if !isOwn(message), let point = next, let known = knownThrough(point.id, in: s) { return (binding.ref, point.providerCheckpoint, known) }
        return nil
    }
}
