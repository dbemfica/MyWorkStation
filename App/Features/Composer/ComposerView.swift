import SwiftUI
import Domain
import Application

/// Compositor (`form.prompt`): texto multilinha, ditado, seletor de agente/modelo e envio.
struct ComposerView: View {
    @Environment(AppModel.self) private var model
    /// Resumo da sessão, sem o rascunho: digitar não refaz o compositor inteiro.
    let session: AgentSession
    let projection: SessionProjection
    let compact: Bool
    @FocusState private var triggerFocused: Bool
    @State private var trigger: ComposerTrigger?
    @State private var dismissedTrigger: ComposerTrigger?
    @State private var menuIndex = 0
    @State private var pendingCursor: Int?
    @State private var editorFocused = false

    private var openTrigger: ComposerTrigger? {
        guard let trigger, trigger != dismissedTrigger else { return nil }
        return trigger
    }

    private var menuItems: [ComposerMenuItem] {
        guard let openTrigger else { return [] }
        return ComposerMenuItems.items(for: openTrigger, session: session, model: model)
    }

    private var referenceMenu: CombinedReferenceMenu? {
        openTrigger.flatMap { $0.kind == .reference ? model.referenceMenu(for: session.id, query: $0.query) : nil }
    }

    private var menuTitle: String {
        switch openTrigger?.kind {
        case .command?: "Comandos"
        case .skillMention?: "Citar skill"
        case .skillInsert?: "Inserir skill"
        case .file?: "Citar arquivo"
        case .reference?: referenceMenu?.title ?? ""
        case nil: ""
        }
    }

    var body: some View {
        let _ = BodyCounter.hit("ComposerView")
        VStack(alignment: .leading, spacing: 0) {
            let items = menuItems
            let status = referenceMenu?.statusText
            if !items.isEmpty || status != nil {
                ComposerMenuView(title: menuTitle, items: items, selected: min(menuIndex, items.count - 1), status: status, onChoose: choose)
                    .padding(.bottom, Size.space2)
            }
            AccountNoticeView(session: session)
            VStack(alignment: .leading, spacing: Size.space2) {
                if !session.draftAttachments.isEmpty {
                    AttachmentStrip(session: session)
                }
                if isShell {
                    Pill(text: "Terminal", symbol: "terminal", tone: .warning)
                        .accessibilityIdentifier("composer-shell-badge")
                } else if session.isRefining {
                    RefiningBadge(sessionID: session.id)
                } else if session.isPlanning {
                    PlanningBadge(sessionID: session.id)
                }
                inputField
                RefinementOfferRow(sessionID: session.id)
                ComposerTools(session: session, projection: projection, compact: compact)
                    .padding(.top, Size.space2)
            }
            .padding(Size.space4)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: Size.radiusComposer))
            .overlay {
                RoundedRectangle(cornerRadius: Size.radiusComposer)
                    .strokeBorder(
                        model.dictation.isListening(session.id) ? Palette.recording : isShell ? Palette.warning : editorFocused ? Palette.accent : Palette.border,
                        lineWidth: Size.borderWidth
                    )
                    .allowsHitTesting(false)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("composer-container")

            hint
                .padding(.top, Size.space2)
                .padding(.horizontal, Size.space1)
        }
        .onDisappear { updateSearch(for: nil) }
        .modifier(RefinementCancelAlert())
    }

    private var isShell: Bool { projection.draftMode.isShell }

    /// As listas de `@` e `#` são lidas ao abrir o menu; cada tecla só procura nelas.
    private func updateSearch(for trigger: ComposerTrigger?) {
        if let trigger, trigger.kind == .file, let folder = session.workingDirectory {
            model.projectFiles.show(trigger.query, in: folder, for: session.id)
        } else {
            model.projectFiles.close(for: session.id)
        }
        if let trigger, trigger.kind == .reference {
            model.showReferences(trigger.query, in: session.workingDirectory, for: session.id)
        } else {
            model.closeReferences(for: session.id)
        }
    }

    private var inputField: some View {
        ComposerInput(
            projection: projection,
            placeholder: ComposerPlaceholder.text(suggestion: session.promptSuggestion, hasFolder: session.workingDirectory != nil,
                                                  hasGitHub: model.isGitHubConnected, hasAzure: model.isAzureConnected),
            onTrigger: { new in
                if new?.kind != trigger?.kind || new?.location != trigger?.location { menuIndex = 0 }
                if new == nil { dismissedTrigger = nil }
                if trigger != new {
                    trigger = new
                    updateSearch(for: new)
                }
            },
            onMenuKey: handleMenuKey,
            onHistory: { up in
                let moved = up ? model.sessions.previousPrompt(session.id) : model.sessions.nextPrompt(session.id)
                if moved { pendingCursor = (model.sessions.session(session.id)?.draft as NSString?)?.length ?? 0 }
                return moved
            },
            onAcceptSuggestion: {
                guard model.sessions.acceptPromptSuggestion(session.id) else { return false }
                pendingCursor = (model.sessions.session(session.id)?.draft as NSString?)?.length ?? 0
                return true
            },
            onFocus: { if editorFocused != $0 { editorFocused = $0 } },
            pendingCursor: $pendingCursor)
    }

    // MARK: Menu de comandos e skills

    private func handleMenuKey(_ key: ComposerMenuKey) -> Bool {
        let items = menuItems
        guard !items.isEmpty else {
            // Só há o aviso da busca: Esc o fecha, e as outras teclas seguem para o editor.
            guard key == .dismiss, referenceMenu != nil else { return false }
            dismissedTrigger = trigger
            return true
        }
        switch key {
        case .up: menuIndex = (min(menuIndex, items.count - 1) - 1 + items.count) % items.count
        case .down: menuIndex = (min(menuIndex, items.count - 1) + 1) % items.count
        case .accept: choose(items[min(menuIndex, items.count - 1)])
        case .dismiss: dismissedTrigger = trigger
        }
        return true
    }

    private func choose(_ item: ComposerMenuItem) {
        guard let current = openTrigger else { return }
        if item.action == .showClosed { return model.showClosedReferences(for: session.id) }
        let draft = projection.draft
        trigger = nil
        updateSearch(for: nil)
        switch item.action {
        case .run(let command):
            // Comando sem argumento: roda na hora (ou entra na fila se o agente estiver trabalhando).
            model.sessions.updateDraft(session.id, command)
            model.send()
        case .insert(let text):
            replace(current, with: text, in: draft)
        case .insertReference(let reference, let text):
            replace(current, with: text, in: draft)
            model.addReference(reference, to: session.id)
        case .showClosed: break
        case .insertSkill(let skill):
            Task {
                let body = await model.tools.insertText(for: skill)
                replace(current, with: body + " ", in: draft)
            }
        }
    }

    private func replace(_ trigger: ComposerTrigger, with text: String, in draft: String) {
        let (updated, cursor) = trigger.apply(text, to: draft)
        model.sessions.updateDraft(session.id, updated)
        pendingCursor = cursor
        model.focusComposerToken += 1
    }

    private func refiningHint(_ refinement: RequirementRefinement) -> String {
        if !refinement.hasStarted { return "A mensagem sai quando o card for lido." }
        return refinement.phase == .reviewing ? "Escreva o que mudar na especificação ou aprove no cartão."
            : "Escreva para continuar o refinamento."
    }

    private var submitAction: SendWhileRunning? { model.sessions.pendingSubmitAction(session.id) }

    private var dictationHint: String? {
        let phase = model.dictation.phase(for: session.id)
        if phase == .idle { return model.dictation.activeSession == session.id ? model.dictation.notice : nil }
        if case .listening(let partial) = phase, !partial.isEmpty { return "Ouvindo: “\(partial)”" }
        return phase.message
    }

    private var dictationHintIsProblem: Bool {
        switch model.dictation.phase(for: session.id) {
        case .permissionDenied, .modelMissing, .unsupported, .failed: true
        default: false
        }
    }

    @ViewBuilder private var hint: some View {
        Group {
            if let status = dictationHint {
                Text(status).foregroundStyle(dictationHintIsProblem ? Palette.warning : Palette.textSecondary)
                    .accessibilityIdentifier("dictation-status")
                    .accessibilityAddTraits(.updatesFrequently)
            } else if isShell {
                Text("Enter roda em \(((session.workingDirectory ?? NSHomeDirectory()) as NSString).lastPathComponent) sem chamar o agente. Apague o ! para voltar.")
                    .lineLimit(1)
            } else if session.status == .paused {
                HStack(spacing: Size.space1) {
                    Text("Sessão pausada.")
                    Button("Retomar sessão") { model.sessions.resume(session.id) }.buttonStyle(WSButtonStyle(variant: .link))
                }
            } else if model.accounts.block(session.selection.account) != nil {
                Text("O envio está bloqueado até a conta ser resolvida. O rascunho continua aqui.")
            } else if !model.sessions.isRuntimeAvailable(session.selection.account) {
                Text("\(model.agentShortName(session.selection.providerID)) não está conectado. Conecte em Configurações ou escolha outro agente.")
            } else if !session.pendingApprovals.isEmpty {
                Text("Escreva e tecle Enter para recusar a aprovação e orientar o agente.")
            } else if let question = session.pendingQuestions.first {
                Text(question.acceptsReply && session.pendingQuestions.count == 1 ? "Escolha uma opção ou escreva a sua resposta e tecle Enter."
                        : "Responda no cartão. Enviar um texto dispensa a pergunta e orienta o agente.")
            } else if session.isRefining, !session.status.isActive, let refinement = session.refinement {
                Text(refiningHint(refinement))
            } else if session.awaitsPlanDecision {
                Text(session.isPlanning ? "Escreva o que mudar no plano ou escolha Implementar no cartão."
                        : "Escolha Implementar no cartão. Uma mensagem nova deixa o plano de lado.")
            } else if session.status.isActive {
                Text(submitAction == .steer ? "Enter orienta o turno em andamento; ⌘ + Enter põe na fila." :
                        (model.sessions.runtimeCapabilities(session.selection.account).steer ? "Enter põe na fila; ⌘ + Enter orienta o turno em andamento." : "Enter põe na fila; a mensagem sai quando o turno terminar."))
            } else if session.isAwaitingBackground {
                Text("O agente espera uma tarefa em segundo plano. Enter já envia outra mensagem.")
            } else if !session.context.isEmpty {
                Text("Enter para enviar. \(session.context.count) \(session.context.count == 1 ? "item de contexto será enviado" : "itens de contexto serão enviados") a \(model.agentLabel(session.selection.account)).")
            } else {
                Text("Enter para enviar. Shift + Enter insere uma linha.")
            }
        }
        .type(Typo.metadata)
        .foregroundStyle(Palette.textSecondary)
        .frame(minHeight: 18, alignment: .leading)
    }
}

/// Etiqueta do modo de planejamento, com o botão de sair dele.
private struct PlanningBadge: View {
    @Environment(AppModel.self) private var model
    let sessionID: SessionID

    var body: some View {
        HStack(spacing: Size.space1) {
            Pill(text: "Planejando", symbol: "list.bullet.clipboard", tone: .busy)
                .help("O agente propõe um plano antes de alterar o projeto")
            IconButton(symbol: "xmark", label: "Sair do planejamento", size: 24) { _ = model.sessions.setPlanning(sessionID, false) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("composer-planning-badge")
    }
}

/// Editor ligado ao rascunho. É a única parte do compositor que muda a cada tecla.
private struct ComposerInput: View {
    @Environment(AppModel.self) private var model
    let projection: SessionProjection
    let placeholder: String
    let onTrigger: (ComposerTrigger?) -> Void
    let onMenuKey: (ComposerMenuKey) -> Bool
    let onHistory: (_ up: Bool) -> Bool
    let onAcceptSuggestion: () -> Bool
    let onFocus: (Bool) -> Void
    @Binding var pendingCursor: Int?
    @State private var height: CGFloat = Size.composerTextMinHeight

    private var font: FontPreferences {
        var font = model.preferences.font
        if projection.draftMode.isShell { font.family = .monospaced }
        return font
    }

    var body: some View {
        let id = projection.id
        let draft = projection.draft
        ComposerTextView(
            text: Binding(get: { draft }, set: { model.sessions.updateDraft(id, $0) }),
            height: $height,
            placeholder: placeholder,
            canSend: { model.canSubmitDraft(id) },
            onSend: { model.send(alternate: $0) },
            onEditQueued: { model.sessions.editLastQueued(id) },
            onSendQueuedNow: { model.sessions.sendFirstQueuedNow(id) },
            focusToken: model.focusComposerToken,
            accessibilityLabel: projection.draftMode.isShell ? "Comando do terminal" : "Mensagem para o agente",
            onTrigger: onTrigger,
            onMenuKey: onMenuKey,
            onHistory: onHistory,
            onAcceptSuggestion: onAcceptSuggestion,
            onFocus: onFocus,
            pendingCursor: $pendingCursor,
            font: font,
            onPaste: { paste in
                switch paste {
                case .files(let urls): model.attach(urls, to: id)
                case .image(let data): model.attachImage(data, to: id)
                case .largeText(let text): model.attachPastedText(text, to: id)
                }
                return true
            })
            .frame(height: height)
    }
}

/// Modo de permissão da sessão (⌘ + Shift + A). Lista só os modos que o agente aceita.
struct PermissionModeMenu: View {
    @Environment(AppModel.self) private var model
    let session: AgentSession
    let compact: Bool

    var body: some View {
        let modes = model.sessions.supportedPermissionModes(session.selection.account)
        Menu {
            ForEach(modes, id: \.self) { mode in
                Button {
                    model.sessions.setPermissionMode(session.id, mode)
                } label: {
                    if mode == session.permissionMode { Label(mode.label, systemImage: "checkmark") } else { Text(mode.label) }
                }
                .help(mode.detail)
            }
            if !modes.contains(session.permissionMode) {
                Divider()
                Text("\(session.permissionMode.label) não é oferecido por este agente; o turno usa Supervisionado.")
            }
            Divider()
            Text("Vale a partir do próximo turno.")
        } label: {
            HStack(spacing: Size.space1) {
                Image(systemName: session.permissionMode.symbol)
                if !compact { Text(session.permissionMode.label).lineLimit(1) }
            }
            .foregroundStyle(session.permissionMode == .fullAccess ? Palette.warning : Palette.textSecondary)
            .frame(minHeight: Size.controlHeight)
            .padding(.horizontal, Size.space2)
        }
        .clickableCursor()
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Permissões: \(session.permissionMode.label). \(session.permissionMode.detail) (⌘ + Shift + A)")
        .accessibilityLabel("Modo de permissão")
        .accessibilityValue(session.permissionMode.label)
    }
}

extension PermissionMode {
    var symbol: String {
        switch self {
        case .supervised: "hand.raised"
        case .acceptEdits: "pencil.and.outline"
        case .auto: "wand.and.stars"
        case .fullAccess: "exclamationmark.shield"
        }
    }
}

/// Mensagens na fila da sessão, com remover e enviar agora (quando o agente aceita orientação).
struct QueueStrip: View {
    @Environment(AppModel.self) private var model
    let session: AgentSession
    /// Vive mesmo com a fila vazia: o que já estava nela ao abrir a sessão aparece direto.
    @State private var entrances = EntranceMemory()

    var body: some View {
        let _ = entrances.track(session.queuedMessages.map { "\($0.id)" })
        if !session.queuedMessages.isEmpty {
            VStack(alignment: .leading, spacing: Size.space1) {
                Text(session.queuedMessages.count == 1 ? "1 mensagem na fila" : "\(session.queuedMessages.count) mensagens na fila")
                    .type(Typo.caption).foregroundStyle(Palette.textSecondary)
                    .accessibilityAddTraits(.isHeader)
                ForEach(Array(session.queuedMessages.enumerated()), id: \.element.id) { index, queued in
                    HStack(spacing: Size.space2) {
                        Image(systemName: "clock").font(.system(size: 11)).foregroundStyle(Palette.textSecondary).accessibilityHidden(true)
                        Text(queued.text).type(Typo.body).foregroundStyle(Palette.text).lineLimit(1).truncationMode(.tail)
                        if let agent = model.queuedAgentLabel(queued, in: session) {
                            Text("para \(agent)").type(Typo.caption).foregroundStyle(Palette.textSecondary).lineLimit(1).layoutPriority(1)
                                .help("Esta mensagem vai ao agente escolhido quando ela foi escrita.")
                        }
                        Spacer(minLength: Size.space2)
                        if index == 0, model.sessions.pendingSubmitAction(session.id, alternate: false) != nil,
                           model.sessions.canSendFirstQueuedNow(session.id) {
                            Button("Enviar agora") { model.sessions.sendFirstQueuedNow(session.id) }
                                .buttonStyle(WSButtonStyle(variant: .link))
                                .help("Orientar o turno em andamento com esta mensagem (⌃ + Enter)")
                        }
                        IconButton(symbol: "xmark", label: "Remover da fila: \(queued.text)", size: 24) {
                            model.sessions.removeQueued(session.id, queued.id)
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .entrance(key: "\(queued.id)")
                }
                Text("⌥ + ↑ no compositor vazio edita a última.").type(Typo.caption).foregroundStyle(Palette.textSecondary)
            }
            .padding(.horizontal, Size.space3)
            .padding(.vertical, Size.space2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Size.radiusSurface).fill(Palette.surface))
            .overlay(RoundedRectangle(cornerRadius: Size.radiusSurface).strokeBorder(Palette.separator))
            .accessibilityElement(children: .contain)
            .environment(\.entranceMemory, entrances)
        }
    }
}

/// Gatilho do seletor (`.model-trigger`): agente, modelo e resumo das opções.
struct ModelTrigger: View {
    @Environment(AppModel.self) private var model
    let session: AgentSession
    let showSummary: Bool

    var body: some View {
        @Bindable var bindable = model
        Button {
            model.isModelPickerPresented.toggle()
        } label: {
            HStack(spacing: Size.space2) {
                if let asset = ModelProviderIcon.asset(for: session.selection.providerID) {
                    ModelProviderIcon(
                        asset: asset,
                        usesDesktopMark: session.selection.providerID == ConnectorID("codex")
                    )
                } else {
                    Image(systemName: "sparkles")
                        .accessibilityHidden(true)
                }
                Text(title).lineLimit(1)
                if showSummary, let effort = session.selection.effort {
                    Text("· \(EffortLabel.text(effort))").foregroundStyle(Palette.textSecondary).lineLimit(1)
                }
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
            }
        }
        .buttonStyle(WSButtonStyle(variant: .quiet, isSelected: model.isModelPickerPresented))
        .help(model.accounts.hasSeveral(session.selection.providerID) ? "Selecionar agente, conta e modelo (⌘ + Shift + M)" : "Selecionar agente e modelo (⌘ + Shift + M)")
        .accessibilityLabel("Selecionar agente e modelo")
        .accessibilityValue(title)
        .popover(isPresented: $bindable.isModelPickerPresented, arrowEdge: .top) {
            ModelPickerView(sessionID: session.id)
        }
    }

    var title: String {
        let agent = model.agentLabel(session.selection.account)
        if let m = model.sessions.model(for: session.selection) { return "\(agent) · \(m.displayName)" }
        return session.selection.modelID.isEmpty ? agent : "\(agent) · \(session.selection.modelID)"
    }
}
