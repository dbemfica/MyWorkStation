import Foundation
import Domain

/// O que já esperava a pessoa quando a etapa começou: só o que é novo interrompe a sequência.
struct SequenceBaseline {
    var questions: Set<String> = []
    var plan: UUID?
}

/// O que desfaz um começo em que nada saiu.
struct SequenceStart {
    /// Mensagem com o texto digitado, quando há etapas.
    var origin: UUID?
    /// Item da fila de onde a sequência saiu; sem ele, o texto volta ao campo.
    var queued: QueuedMessage?
    var status: SessionStatus
}

/// Comandos personalizados: resolver no envio, conferir tudo, rodar uma etapa por vez e parar no primeiro problema.
/// Um prompt ou argumento nunca entra em erro, aviso ou log: as mensagens daqui citam só o nome da etapa.
extension SessionsController {
    enum CustomResolution {
        /// O texto não é um comando personalizado.
        case none
        case sequence(CommandSequence)
        case invalid(NormalizedError)
    }

    // MARK: Resolver e conferir

    func resolveCustom(_ text: String, in s: AgentSession) -> CustomResolution {
        guard case .provider(let name, let arguments)? = SlashCommand.parse(text),
              let command = CustomCommandRules.find(name, in: customCommands) else { return .none }
        switch CustomCommandRules.expand(command, arguments: arguments, in: customCommands, reserved: AppCommand.names) {
        case .failure(let issue):
            return .invalid(NormalizedError(code: "command-invalid", message: issue.message,
                                            recovery: AppText("commands.fixInSettings", "Corrija o comando em Configurações → Comandos.")))
        case .success(let steps):
            return .sequence(CommandSequence(typed: text, steps: steps, context: s.context, attachments: s.draftAttachments, selection: s.selection))
        }
    }

    /// Comandos que cada agente já anunciou, para escolher como etapa.
    public func announcedCommands() -> [ConnectorID: [String]] {
        var found: [ConnectorID: Set<String>] = [:]
        for s in sessions {
            found[s.selection.providerID, default: []].formUnion(s.runtimeInfo?.commands ?? [])
            for binding in s.bindings { found[binding.account.providerID, default: []].formUnion(binding.runtimeInfo?.commands ?? []) }
        }
        return found.filter { !$0.value.isEmpty }.mapValues { $0.sorted() }
    }

    /// Vale o anúncio desta conversa. Sem ele, o de outra da mesma conta e pasta, porque cada pasta pode ter comandos próprios.
    private func isAnnounced(_ name: String, by account: AgentAccountRef, in s: AgentSession) -> Bool {
        if let own = runtimeInfo(of: account, in: s)?.commands { return own.contains(name) }
        return sessions.contains { other in
            other.id != s.id && other.workingDirectory == s.workingDirectory && runtimeInfo(of: account, in: other)?.commands?.contains(name) == true
        }
    }

    /// Por que a etapa não pode rodar agora; `nil` quando pode.
    private func block(_ step: CommandSequence.Step, _ sequence: CommandSequence, in s: AgentSession) -> AppText? {
        let account = sequence.selection.account
        if let block = accounts?.block(account) { return block.error.shownMessage }
        guard isRuntimeAvailable(account) else { return AppText("core.theSelectedAgentIsntConnected", "O agente selecionado não está conectado.") }
        let caps = runtimeCapabilities(account)
        if step.phase == .main, !caps.imageAttachments, sequence.attachments.contains(where: { $0.kind == .image }) {
            return AttachmentRejection.imagesUnsupported.message
        }
        switch step.action {
        case .app(let name):
            guard let command = AppCommand(rawValue: name), AppCommand.sequenceSteps.contains(command) else {
                return AppText("commands.stepUnavailable", "este comando não pode ser usado como etapa.")
            }
            if command == .compact, !caps.compact { return AppText("core.thisAgentDoesntOfferContextCompaction", "Este agente não oferece compactação de contexto.") }
            if command == .clear, s.isRefining { return AppText("commands.clearDuringRefinement", "/clear encerraria o refinamento em andamento.") }
            return nil
        case .agent(let provider, let name, _):
            guard provider == account.providerID else { return AppText("commands.otherAgent", "este comando é de outro agente.") }
            guard isAnnounced(name, by: account, in: s) else {
                return AppText("commands.notAnnounced", "o agente ainda não anunciou este comando para esta conta e pasta.")
            }
        case .prompt: break
        }
        return s.isPlanning && !caps.planMode ? AppText("core.thisAgentDoesntOfferPlanningMode", "Este agente não oferece o modo de planejamento.") : nil
    }

    private func blockedError(_ step: CommandSequence.Step, _ reason: AppText) -> NormalizedError {
        NormalizedError(code: "command-blocked", message: AppText("commands.stepBlocked", "A etapa /\(step.name) está bloqueada: \(reason)", step.name, reason))
    }

    // MARK: Começar

    /// Confere todas as etapas e começa. `false` deixa o rascunho ou o item da fila como estava, com o motivo em `lastError`.
    func beginSequence(_ id: SessionID, _ sequence: CommandSequence, queued: QueuedMessage? = nil) -> Bool {
        guard let s = session(id), !isRunning(id), !s.isRunningSequence else { return false }
        for step in sequence.steps {
            guard let reason = block(step, sequence, in: s) else { continue }
            mutate(id) { $0.lastError = blockedError(step, reason) }
            return false
        }
        var origin: UUID?
        mutate(id) { s in
            if queued == nil {
                s.draft = ""
                s.draftAttachments = []
            }
            s.commandSequence = sequence
            s.status = .running
            s.runStartedAt = Date()
            s.lastError = nil
            s.promptSuggestion = nil
            guard !sequence.isSingle else { return }
            var message = Message(role: .user, text: sequence.typed, selection: sequence.selection, contextSnapshot: sequence.context)
            message.attachmentList = sequence.attachments
            message.startsSequence = true
            s.messages.append(message)
            origin = message.id
        }
        sequenceStops.remove(id)
        sequenceStarts[id] = SequenceStart(origin: origin, queued: queued, status: s.status)
        let account = sequence.selection.account
        guard commitState != nil || accounts?.checksLogin(account) == true else {
            runStep(id)
            return true
        }
        sequenceGaps[id] = Task { [weak self] in
            var failure = self?.accounts?.checksLogin(account) == true ? await self?.accounts?.verifyLogin(account) : nil
            if failure == nil, let commit = self?.commitState, await !commit() {
                failure = NormalizedError(code: "command-not-saved",
                                          message: AppText("commands.notSaved", "Não foi possível salvar a conversa antes de começar. Nada foi enviado."),
                                          recovery: AppText("core.checkYourDiskSpaceAndSend", "Confira o espaço em disco e envie de novo."))
            }
            guard let self, !Task.isCancelled, self.session(id)?.commandSequence?.id == sequence.id else { return }
            self.sequenceGaps[id] = nil
            if failure != nil || self.sequenceStops.contains(id) {
                self.interruptSequence(id, failure)
            } else {
                self.runStep(id)
            }
        }
        return true
    }

    /// A primeira etapa saiu: daqui em diante, parar não desfaz o começo.
    private func noteStarted(_ id: SessionID, _ sequence: CommandSequence) {
        guard sequenceStarts.removeValue(forKey: id) != nil, !sequence.isSingle else { return }
        mutate(id) { s in
            s.promptHistory.append(sequence.typed)
            if s.messages.count(where: \.isTyped) == 1, s.hasDefaultTitle { s.suggestTitle(for: sequence.typed) }
        }
    }

    /// Nada saiu: a conversa volta ao que era, e o texto, ao lugar de onde veio.
    private func undoStart(_ id: SessionID, _ sequence: CommandSequence, _ start: SequenceStart, failure: NormalizedError?) {
        forgetSequence(id)
        mutate(id) { s in
            s.messages.removeAll { $0.id == start.origin }
            s.commandSequence = nil
            // Um turno do próprio agente pode ter terminado nesse meio-tempo: o resultado dele fica.
            if s.status == .running { s.status = start.status }
            s.runStartedAt = nil
            s.lastError = failure ?? s.lastError
            guard start.queued == nil else { return }
            restoreDraft(&s, text: sequence.typed)
            for item in sequence.attachments where !s.draftAttachments.contains(where: { $0.id == item.id }) { s.draftAttachments.append(item) }
        }
        if let queued = start.queued { enqueue(id, queued, atFront: true) }
    }

    // MARK: Etapas

    /// Roda a etapa atual.
    private func runStep(_ id: SessionID) {
        guard let s = session(id), let sequence = s.commandSequence, sequence.state == .running, let step = sequence.current else { return }
        // O agente começou um turno próprio neste intervalo: a etapa sai quando ele terminar.
        guard !isRunning(id) else {
            waitingSteps.insert(id)
            return
        }
        guard !sequenceStops.contains(id) else { return interruptSequence(id) }
        if let reason = block(step, sequence, in: s) { return interruptSequence(id, blockedError(step, reason)) }
        sequenceBaselines[id] = SequenceBaseline(questions: Set(s.pendingQuestions.map(\.id)), plan: s.planProposal?.messageID)

        let mark = sequence.isSingle ? nil : sequence.mark
        let context = step.phase == .main ? sequence.context : [], attachments = step.phase == .main ? sequence.attachments : []
        let started: Bool
        switch step.action {
        case .prompt(let prompt):
            started = startTurn(id, text: prompt, context: context, attachments: attachments, selection: sequence.selection,
                                shown: sequence.isSingle ? sequence.typed : "/\(step.name)", step: mark)
            // Recusado antes do aceite, o texto de um comando sem etapas volta ao campo.
            if started, sequence.isSingle { noteDraftHandoff(id) }
        case .agent(_, let name, let arguments):
            let text = "/\(name)" + (arguments.isEmpty ? "" : " \(arguments)")
            started = startTurn(id, text: text, context: [], selection: sequence.selection, defersHistory: true, step: mark)
        case .app(let name):
            guard AppCommand(rawValue: name) != .compact else {
                started = startTurn(id, text: "/compact", context: [], command: .compact, selection: sequence.selection, step: mark)
                break
            }
            noteStarted(id, sequence)
            return runLocalStep(id, AppCommand(rawValue: name), mark, account: sequence.selection.account)
        }
        if started { noteStarted(id, sequence) } else { interruptSequence(id, session(id)?.lastError) }
    }

    private func runLocalStep(_ id: SessionID, _ command: AppCommand?, _ mark: CommandStepMark?, account: AgentAccountRef) {
        mutate(id) { s in
            var row = Message(role: .system, text: "/\(command?.rawValue ?? "")")
            row.step = mark
            s.messages.append(row)
            s.status = .running
        }
        switch command {
        case .clear:
            clearConversation(id)
            advanceSequence(id)
        case .context:
            showContext(id)
            advanceSequence(id)
        case .restart:
            guard let runtime = runtime(for: account), let s = session(id), let sequence = s.commandSequence else { return interruptSequence(id) }
            let ref = s.validBinding(account)?.ref
            sequenceGaps[id] = Task { [weak self] in
                await runtime.restartSession(sessionID: id, providerSessionRef: ref)
                guard let self, !Task.isCancelled, self.session(id)?.commandSequence?.id == sequence.id else { return }
                self.sequenceGaps[id] = nil
                self.noteRestart(id)
                self.advanceSequence(id)
            }
        default: interruptSequence(id)
        }
    }

    private func advanceSequence(_ id: SessionID) {
        guard let sequence = session(id)?.commandSequence, sequence.state == .running else { return }
        guard !sequenceStops.contains(id) else { return interruptSequence(id) }
        guard sequence.index + 1 < sequence.steps.count else { return finishSequence(id) }
        mutate(id) { $0.commandSequence?.index += 1 }
        runStep(id)
    }

    /// Um turno da sequência terminou, da etapa ou do agente retomando sozinho. Só um fim bem-sucedido libera a próxima.
    func sequenceTurnEnded(_ id: SessionID, succeeded: Bool) {
        guard let s = session(id), let sequence = s.commandSequence, sequence.state == .running, !isRunning(id), sequenceGaps[id] == nil else { return }
        if waitingSteps.remove(id) != nil { return runStep(id) }
        if succeeded, !s.pendingApprovals.isEmpty, !sequenceStops.contains(id) {
            return interruptSequence(id, reason: AppText("commands.approvalPending", "há uma aprovação esperando a sua decisão."))
        }
        guard succeeded, s.status == .completed, !sequenceStops.contains(id) else { return interruptSequence(id, s.status == .failed ? s.lastError : nil) }
        if let reason = pendingDecision(s, sequence) {
            // Sem outras etapas, é o fim normal de um turno que deixou uma decisão: só a fila espera.
            return sequence.isSingle ? finishSequence(id, holdsQueue: true) : interruptSequence(id, reason: reason)
        }
        guard !s.isAwaitingBackground else { return }
        advanceSequence(id)
    }

    /// A etapa deixou algo que só a pessoa decide.
    private func pendingDecision(_ s: AgentSession, _ sequence: CommandSequence) -> AppText? {
        let baseline = sequenceBaselines[s.id] ?? SequenceBaseline()
        if s.awaitsPlanDecision, s.planProposal?.messageID != baseline.plan { return AppText("commands.planPending", "há um plano esperando a sua decisão.") }
        let asksInRefinement: Bool = if case .app? = sequence.current?.action { false } else { s.refinement?.phase == .awaitingReply }
        if asksInRefinement || openQuestions.contains(s.id) || s.pendingQuestions.contains(where: { !baseline.questions.contains($0.id) }) {
            return AppText("commands.questionPending", "o agente espera uma resposta.")
        }
        return nil
    }

    /// `holdsQueue`: a fila espera a decisão que o turno deixou, até o próximo envio.
    private func finishSequence(_ id: SessionID, holdsQueue: Bool = false) {
        forgetSequence(id)
        mutate(id) { s in
            if holdsQueue { s.commandSequence?.state = .interrupted } else { s.commandSequence = nil }
            s.status = .completed
            s.runStartedAt = nil
        }
        onTurnCompleted?(id)
        conclude(id)
        advanceQueue(id)
    }

    // MARK: Parar

    /// A conta da sequência começou um trabalho que o app não acompanha, porque outra está selecionada: a próxima etapa
    /// sairia sem saber se ele terminou. Na última, nenhuma depende dele.
    func sequenceLostTrack(_ s: AgentSession, of account: AgentAccountRef) {
        guard let sequence = s.commandSequence, sequence.state == .running, sequence.selection.account == account,
              sequence.index + 1 < sequence.steps.count else { return }
        if isRunning(s.id) || sequenceGaps[s.id] != nil { sequenceStops.insert(s.id) } else { interruptSequence(s.id) }
    }

    /// Para antes da próxima etapa, ou desfaz o começo se nenhuma saiu. O que já terminou continua na conversa, e a fila espera a pessoa.
    func interruptSequence(_ id: SessionID, _ error: NormalizedError? = nil, reason: AppText? = nil) {
        guard let s = session(id), let sequence = s.commandSequence, sequence.state == .running else { return }
        if let start = sequenceStarts[id] { return undoStart(id, sequence, start, failure: error) }
        forgetSequence(id)
        let detail = (reason ?? error?.shownMessage)?.mapping(historyRedactor)
        let failedHere = error != nil && s.status != .failed
        mutate(id) { s in
            s.runStartedAt = nil
            if failedHere {
                s.status = .failed
                s.lastError = error
            } else if s.status == .running || (s.status == .completed && reason == nil) {
                s.status = .paused
            }
            if sequence.isSingle {
                s.commandSequence = nil
            } else {
                s.commandSequence?.state = .interrupted
                s.messages.append(Message(notice: Self.interruption(sequence, detail)))
            }
        }
        if failedHere, let error {
            onNotice?(SessionNotice(sessionID: id, kind: .failed, title: AppText("core.failedTitle", "Falhou: \(s.title)", s.titleText), body: error.shownMessage))
        } else if reason != nil, s.awaitsPlanDecision {
            conclude(id)
        }
    }

    nonisolated static func interruption(_ sequence: CommandSequence, _ detail: AppText?) -> AppText {
        let name = sequence.current?.name ?? "", position = String(sequence.index + 1), total = String(sequence.steps.count)
        guard let detail else {
            return AppText("commands.interrupted", "Sequência interrompida na etapa \(position) de \(total) (/\(name)). As etapas seguintes não rodaram.", position, total, name)
        }
        return AppText("commands.interruptedBecause", "Sequência interrompida na etapa \(position) de \(total) (/\(name)): \(detail) As etapas seguintes não rodaram.",
                       position, total, name, detail)
    }

    /// Solta o que só vale enquanto a sequência roda.
    func forgetSequence(_ id: SessionID) {
        sequenceGaps.removeValue(forKey: id)?.cancel()
        sequenceStops.remove(id)
        sequenceBaselines[id] = nil
        waitingSteps.remove(id)
        openQuestions.remove(id)
        sequenceStarts[id] = nil
    }
}
