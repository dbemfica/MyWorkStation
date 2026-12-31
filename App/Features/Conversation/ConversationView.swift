import SwiftUI
import AppKit
import Domain
import Application

/// Área Agentes: cabeçalho da sessão, conversa, contexto e compositor (`chatView` do protótipo).
struct ConversationView: View {
    @Environment(AppModel.self) private var model
    let padding: CGFloat
    let compact: Bool

    private var margin: CGFloat { compact ? Size.conversationMarginCompact : Size.conversationMargin }

    var body: some View {
        let _ = BodyCounter.hit("ConversationView")
        if let projection = model.sessions.selectedProjection {
            let session = projection.info
            VStack(alignment: .leading, spacing: 0) {
                ConversationHeader(session: session)
                ThreadView(projection: projection)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                VStack(alignment: .leading, spacing: compact ? Size.space2 : Size.space3) {
                    if let error = session.lastError {
                        InlineNotice(tone: .error, title: error.message, detail: error.recovery) {
                            IconButton(symbol: "xmark", label: "Dispensar aviso", size: 28) { model.sessions.clearError(session.id) }
                        }
                    }
                    if let goal = session.goal { GoalStrip(goal: goal) }
                    QueueStrip(session: session)
                    ContextStrip(session: session)
                    ComposerView(session: session, projection: projection, compact: compact)
                }
            }
            .padding(.horizontal, margin)
            .padding(.top, Size.space3)
            .padding(.bottom, compact ? Size.space4 : Size.space8)
            .frame(maxWidth: Size.conversationMaxWidth + margin * 2)
            .frame(maxWidth: .infinity)
            .background(ConversationBackdrop())
            .modifier(AttachmentDropArea { attach($0, to: session.id) })
            .id(session.id)
            .sheet(isPresented: Binding(get: { model.isStashPresented }, set: { model.isStashPresented = $0 })) {
                StashListView(sessionID: session.id)
            }
        } else {
            VStack(spacing: Size.space4) {
                EmptyState(message: "Nenhuma sessão selecionada.", detail: "Crie uma sessão para conversar com um agente.")
                Button("Nova sessão", systemImage: "plus") { model.requestNewSession() }.buttonStyle(WSButtonStyle(variant: .primary))
            }
            .padding(padding)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func attach(_ item: ComposerPaste, to id: SessionID) {
        switch item {
        case .files(let urls): model.attach(urls, to: id)
        case .image(let data): model.attachImage(data, to: id)
        case .largeText(let text): model.attachPastedText(text, to: id)
        }
        model.focusComposerToken += 1
    }
}

/// Luz fria e quase imperceptível no alto do painel, desenhada uma vez, fora da área rolável.
private struct ConversationBackdrop: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        if !reduceTransparency && contrast != .increased {
            ZStack {
                RadialGradient(colors: [Color(.sRGB, red: 0.25, green: 0.45, blue: 0.95, opacity: 0.07), .clear],
                               center: .topLeading, startRadius: 0, endRadius: 460)
                RadialGradient(colors: [Color(.sRGB, red: 0.42, green: 0.22, blue: 0.75, opacity: 0.08), .clear],
                               center: .topTrailing, startRadius: 0, endRadius: 460)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

struct ConversationHeader: View {
    @Environment(AppModel.self) private var model
    let session: AgentSession
    @State private var renaming = false
    @State private var newTitle = ""

    var body: some View {
        let _ = BodyCounter.hit("ConversationHeader")
        HStack(alignment: .top, spacing: Size.space3) {
            VStack(alignment: .leading, spacing: Size.space1) {
                Text(session.title).type(Typo.conversationTitle).foregroundStyle(Palette.textEmphasis)
                    .lineLimit(1).truncationMode(.tail)
                    .help(session.title)
                    .accessibilityAddTraits(.isHeader)
                HStack(spacing: Size.space2) {
                    StatusGlyph(symbol: session.status.symbol, tone: session.status.tone.calm)
                    Text(meta).type(Typo.sessionInfo).foregroundStyle(Palette.textSecondary).lineLimit(1)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(session.project), \(agentName), \(session.status.label)")
            }
            .layoutPriority(-1)
            Spacer(minLength: 0)
            if let worktree = session.worktree {
                Pill(text: worktree.branch, symbol: "arrow.triangle.branch")
                    .help("Worktree do app: \(worktree.path)")
                    .accessibilityLabel("Worktree da sessão na branch \(worktree.branch)")
            }
            LinkedPullRequestPill(session: session)
            IconButton(symbol: "sidebar.right", label: model.panels.state(for: session.id).isVisible ? "Ocultar painel lateral" : "Mostrar painel lateral",
                       size: Size.conversationControl) { model.toggleSidePanel() }
                .accessibilityIdentifier("side-panel-toggle")
            IconButton(symbol: "info.circle", label: "Detalhes da sessão", size: Size.conversationControl) { model.showDetails(of: session.id) }
            Menu {
                Button("Renomear…") { newTitle = session.title; renaming = true }
                Button("Detalhes da sessão…") { model.showDetails(of: session.id) }
                if session.projectID == nil {
                    Button("Escolher pasta de trabalho…") { chooseFolder() }
                }
                Divider()
                if session.workingDirectory != nil {
                    Button("Mudanças da sessão…") { model.workspaceSheet = .changes(session.id, .session) }
                    Button("Mudanças não commitadas…") { model.workspaceSheet = .changes(session.id, .uncommitted) }
                    Button("Commit…") { model.workspaceSheet = .commit(session.id) }
                        .disabled(session.status.isActive)
                    Button("Enviar branch…") {
                        Task {
                            if !(await model.workspace.requestPush(session.id)) {
                                model.showToast("Não foi possível preparar o envio: confira a branch da pasta da sessão.")
                            }
                        }
                    }
                    Button("Abrir pull request…") { model.workspaceSheet = .pullRequest(session.id) }
                    Divider()
                }
                if session.status == .paused {
                    Button("Retomar sessão") { model.sessions.resume(session.id) }
                } else if !session.status.isActive {
                    Button("Pausar sessão") { model.sessions.pause(session.id) }
                }
                Divider()
                Button("Excluir sessão", role: .destructive) { model.sessions.deleteSession(session.id) }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: Size.iconSmall)).foregroundStyle(Palette.textSecondary)
                    .frame(width: Size.conversationControl, height: Size.conversationControl)
            }
            .clickableCursor()
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Opções da sessão")
            .accessibilityLabel("Opções da sessão")
        }
        .padding(.bottom, Size.space3)
        .alert("Renomear sessão", isPresented: $renaming) {
            TextField("Título da tarefa", text: $newTitle)
            Button("Cancelar", role: .cancel) {}
            Button("Renomear") { model.sessions.rename(session.id, title: newTitle) }
        }
    }

    var agentName: String {
        model.agentLabel(session.selection.account)
    }

    var meta: String {
        var parts = [session.project, agentName]
        if let effective = session.runtimeInfo?.model { parts.append(effective) }
        if session.status != .available { parts.append(session.status.label) }
        return parts.joined(separator: " · ")
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Escolher"
        panel.message = "Escolha a pasta em que o agente desta sessão vai trabalhar."
        if panel.runModal() == .OK, let url = panel.url {
            model.sessions.setProject(session.id, project: url.lastPathComponent, workingDirectory: url.path)
        }
    }
}

/// Chaves dos cartões no fim da conversa. As dos blocos vêm de `ConversationTurn.Block.entranceKeys`.
@MainActor
enum ThreadEntrance {
    static let refinement = "refinement"
    static func approval(_ approval: ApprovalRequest) -> String { "approval-\(approval.id)" }
    static func question(_ question: QuestionRequest) -> String { "question-\(question.id)" }
    static func decision(_ message: UUID) -> String { "decision-\(message)" }

    /// Cartões já abertos: aparecem direto ao abrir a conversa.
    static func openCards(_ projection: SessionProjection) -> [String] {
        let thread = projection.thread
        return (thread.plan.map(PlanEntrance.keys) ?? []) + thread.approvals.map(approval) + thread.questions.map(question)
            + (thread.planDecision.map { [decision($0)] } ?? []) + (projection.info.isRefining ? [refinement] : [])
    }
}

private struct ScrollMetrics: Equatable {
    var distanceFromBottom: CGFloat
    var contentHeight: CGFloat
    var viewportHeight: CGFloat
    var offset: CGFloat? { distanceFromBottom.isFinite ? contentHeight - viewportHeight - distanceFromBottom : nil }

    init(_ geometry: ScrollGeometry, following: Bool) {
        distanceFromBottom = geometry.contentSize.height - geometry.contentOffset.y - geometry.containerSize.height
        contentHeight = geometry.contentSize.height
        viewportHeight = geometry.containerSize.height
        // Cada medida diferente abre uma transação, que refaz o layout e muda a altura que a pilha preguiçosa
        // estima, que gera outra medida, sem fim. Para quem lê mais acima, só importa a volta ao fim.
        if !following, distanceFromBottom > ScrollFollow.tolerance {
            distanceFromBottom = .infinity
            contentHeight = 0
            viewportHeight = 0
        }
    }
}

/// Histórico rolável. Mantém a posição de quem lê mensagens anteriores e oferece "Ir para o fim".
/// Este corpo só roda quando entra ou sai um bloco, ou quando mudam plano, aprovações e perguntas: cada linha lê o seu nó.
struct ThreadView: View {
    let projection: SessionProjection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.windowPresentation) private var window
    /// Presa ao fim, a rolagem acompanha as correções de altura da pilha preguiçosa até o leitor rolar.
    @State private var position = ScrollPosition(edge: .bottom)
    @State private var nearBottom = true
    @State private var hasUnseen = false
    /// Fora da observação: a medida muda a cada layout, e gravá-la como estado pediria outro layout.
    @State private var follow = ScrollFollowBox()
    /// Vive com a conversa aberta: a linha que sai e volta pela rolagem não surge de novo.
    @State private var fades = BlockFadeMemory()
    @State private var entrances = EntranceMemory()
    @State private var late = LateContent()
    @State private var glide = DrawnGlide()

    var body: some View {
        let _ = BodyCounter.hit("ThreadView")
        if let timeline = projection.timeline { history(timeline) }
    }

    private func history(_ timeline: SessionTimeline) -> some View {
        let thread = projection.thread
        fades.seed(timeline.openingMessages)
        entrances.seed { timeline.openingKeys.union(ThreadEntrance.openCards(projection)) }
        return ScrollView {
            // A linha de ações, com 28 pt no pé de cada mensagem, completa os 40 pt entre pergunta e resposta.
            LazyVStack(alignment: .leading, spacing: Size.conversationGap) {
                if thread.isEmpty {
                    EmptyState(message: "Escreva ou dite uma tarefa para iniciar a sessão.")
                }
                ForEach(timeline.blockIDs, id: \.self) { id in
                    // Uma única view por linha: a pilha preguiçosa conta e mede as linhas sem montar todas.
                    VStack(alignment: .leading, spacing: 0) {
                        if let node = timeline.block(id) {
                            ConversationBlockView(node: node, timeline: timeline, projection: projection)
                        }
                    }
                }
                if let plan = thread.plan { PlanCard(plan: plan, projection: projection).entrance(key: PlanEntrance.cardKey(plan)) }
                ForEach(thread.approvals) { approval in
                    ApprovalCard(sessionID: projection.id, approval: approval,
                                 subagentName: thread.subagentName(for: approval.subagentID))
                        .entrance(key: ThreadEntrance.approval(approval))
                }
                ForEach(thread.questions) { question in
                    QuestionCard(sessionID: projection.id, request: question).entrance(key: ThreadEntrance.question(question))
                }
                if projection.info.isRefining {
                    RefinementCardView(projection: projection).entrance(key: ThreadEntrance.refinement)
                } else if let decision = thread.planDecision {
                    PlanDecisionCard(projection: projection).entrance(key: ThreadEntrance.decision(decision))
                }
                Color.clear.frame(height: 1)
                    .onGeometryChange(for: Bool.self) { geometry in
                        geometry.bounds(of: .scrollView).map { $0.maxY + ScrollFollow.tolerance >= 0 } ?? false
                    } action: { endChanged(visible: $0) }
                    .onDisappear { endChanged(visible: false) }
            }
            .padding(.vertical, Size.space6)
            .padding(.horizontal, 2)
            .modifier(DrawnGlideModifier(glide: glide))
        }
        .environment(\.blockFadeMemory, fades)
        .environment(\.entranceMemory, entrances)
        .environment(late)
        .scrollPosition($position)
        .scrollIndicators(.automatic)
        // Antes do aviso sobreposto, que tem o próprio rótulo.
        .accessibilityLabel("Histórico da conversa")
        .onScrollGeometryChange(for: ScrollMetrics.self) { [nearBottom] geo in
            ScrollMetrics(geo, following: nearBottom)
        } action: { _, metrics in
            let isNear = follow.value.update(distanceFromBottom: metrics.distanceFromBottom, contentHeight: metrics.contentHeight,
                                             viewportHeight: metrics.viewportHeight)
            if let offset = metrics.offset { follow.offset = offset }
            glide.moved(to: isNear ? metrics.offset : nil, viewport: metrics.viewportHeight)
            show(isNear)
        }
        .background {
            ThreadFollower(timeline: timeline, projection: projection, late: late) { isNews in
                guard nearBottom else {
                    if isNews { hasUnseen = true }
                    return
                }
                if ScrollFollow.glides(isRunning: projection.info.status.isActive, nearBottom: nearBottom,
                                       reduceMotion: reduceMotion || window?.moves == false) {
                    glide.arm()
                }
                position.scrollTo(edge: .bottom)
            }
        }
        .onAppear { position.scrollTo(edge: .bottom) }
        .modifier(ThreadPresence(session: projection.id) { [entrances, fades, projection] in
            guard let timeline = projection.timeline else { return }
            entrances.absorb(timeline.entranceKeys.union(ThreadEntrance.openCards(projection)))
            fades.absorb(timeline.shownMessages)
        })
        .overlay(alignment: .bottom) {
            ZStack {
                if hasUnseen {
                    Button("Ir para o fim", systemImage: "arrow.down") {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: Tokens.Motion.transition)) { position.scrollTo(edge: .bottom) }
                        hasUnseen = false
                    }
                    .buttonStyle(WSButtonStyle(variant: .secondary))
                    .background(RoundedRectangle(cornerRadius: Size.radiusControl).fill(Palette.overlay))
                    .padding(.bottom, Size.space2)
                    .transition(.opacity)
                }
            }
            .animation(reduceMotion || window?.moves == false ? nil : .easeOut(duration: Tokens.Motion.transition), value: hasUnseen)
        }
    }

    private func endChanged(visible: Bool) {
        show(follow.value.setEndVisible(visible))
    }

    private func show(_ isNear: Bool) {
        if nearBottom != isNear {
            nearBottom = isNear
            // Um salto logo depois de um bloco chegar não solta a borda de `ScrollPosition`, e a próxima mensagem
            // levaria o leitor de volta ao fim. No gesto comum, o SwiftUI já soltou, e nada é pedido aqui.
            if !isNear, !position.isPositionedByUser, let offset = follow.offset { position.scrollTo(y: offset) }
        }
        if isNear && hasUnseen { hasUnseen = false }
    }
}

/// Guarda o `ScrollFollow` por referência, para que atualizá-lo não refaça a conversa.
@MainActor
private final class ScrollFollowBox {
    var value = ScrollFollow()
    /// Última posição medida.
    var offset: CGFloat?
}

/// Observa as novidades da conversa num só lugar: um lote de mudanças pede no máximo uma rolagem.
private struct ThreadFollower: View {
    /// O que faz a conversa crescer por baixo. Saída de ação em grupo fechado não entra.
    private struct News: Equatable {
        var content: Int
        /// Aprovações, perguntas e plano à espera do usuário.
        var requests: [String]
        var plan: AgentPlan?
        /// Análise de texto longo que terminou depois da mudança.
        var late: Int
        /// Arquivos de um turno, lidos depois que ele termina ou quando volta à tela.
        var turnFiles: Int

        /// Algo além dos arquivos de um turno, que só importam para quem está no fim.
        func isNews(since old: News) -> Bool {
            var old = old
            old.turnFiles = turnFiles
            return self != old
        }
    }

    @Environment(AppModel.self) private var model
    let timeline: SessionTimeline
    let projection: SessionProjection
    let late: LateContent
    /// Recebe se há novidade para quem lê mais acima.
    let onChange: (_ isNews: Bool) -> Void

    var body: some View {
        let thread = projection.thread
        Color.clear
            .onChange(of: News(content: timeline.shownRevision, requests: thread.approvals.map(\.id) + thread.questions.map(\.id)
                                + (thread.planDecision.map { [$0.uuidString] } ?? []) + refinementNews,
                               plan: thread.plan, late: late.arrivals, turnFiles: late.turnFiles)) { old, new in
                onChange(new.isNews(since: old))
            }
            .onChange(of: projection.info.refinement?.phase) { _, phase in announce(phase) }
            .onChange(of: timeline.commandStates) { old, new in announce(old: old, new: new) }
            .accessibilityHidden(true)
    }

    /// O cartão cresce a cada fase e a cada conferência do card.
    private var refinementNews: [String] {
        guard let refinement = projection.info.refinement, refinement.isActive else { return [] }
        let check = switch model.sessions.refinementChecks[projection.id] {
        case nil, .reading?: ""
        case .changed?: "mudou"
        case .newComments?: "comentários"
        case .failed?: "falhou"
        }
        return [refinement.phase.rawValue, check]
    }

    private func announce(_ phase: RequirementRefinement.Phase?) {
        guard let phase else { return }
        let text = RefinementText.title(phase, replyIsQuestion: projection.info.refinement?.replyIsQuestion == true)
        AccessibilityNotification.Announcement(text).post()
    }

    private func announce(old: [String: ActivityItem.State], new: [String: ActivityItem.State]) {
        for (id, state) in new where old[id] != state {
            guard let item = timeline.activity(id)?.item, item.isUserCommand || !model.preferences.hideToolCalls else { continue }
            let text: String
            switch state {
            case .running: text = "Comando iniciado: \(item.title)"
            case .completed: text = "Comando concluído: \(item.title)"
            case .failed: text = "Comando falhou: \(item.title)" + (item.exitCode.map { ", código \($0)" } ?? "")
            case .declined: text = "Comando interrompido: \(item.title)"
            }
            AccessibilityNotification.Announcement(text).post()
        }
    }
}

/// Um bloco da conversa, lido do seu nó.
private struct ConversationBlockView: View {
    let node: BlockNode
    let timeline: SessionTimeline
    let projection: SessionProjection

    var body: some View {
        switch node.block {
        case .message(let message):
            // Só a mensagem da pessoa tem chave: a resposta do agente já surge por blocos.
            if let key = node.block.entranceKeys.first {
                LiveMessageView(id: message.id, timeline: timeline, projection: projection).entrance(key: key)
            } else {
                LiveMessageView(id: message.id, timeline: timeline, projection: projection)
            }
        case .turn(let turn):
            ConversationTurnView(turn: turn, timeline: timeline, projection: projection)
        case .segment(let segment):
            TurnSegmentActivityView(segment: segment, timeline: timeline, projection: projection).entrance(key: segment.entranceKey)
        case .turnFiles(let turn):
            ContinuedTurnFooterView(turn: turn, projection: projection)
        case .activities(_, let items):
            if let command = node.block.userCommand {
                UserCommandCard(item: command, timeline: timeline, projection: projection).entrance(key: node.id)
            } else {
                ActivityGroupsView(items: items, subagentName: { projection.thread.subagentName(for: $0) }, timeline: timeline)
                    .entrance(key: node.id)
            }
        }
    }
}

/// Mensagem ligada ao seu nó: o texto que chega refaz só esta linha.
struct LiveMessageView: View {
    let id: UUID
    let timeline: SessionTimeline
    let projection: SessionProjection

    var body: some View {
        if let node = timeline.message(id), !node.repeatsQuestion { MessageView(message: node.shown, projection: projection).id(id) }
    }
}

struct MessageView: View {
    @Environment(AppModel.self) private var model
    let message: Message
    let projection: SessionProjection
    @State private var confirmingEdit = false
    @State private var hovering = false
    @FocusState private var focusedAction: Action?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Action: Hashable { case menu, copy, speech }
    private var isUser: Bool { message.role == .user }
    /// Resposta sem nenhum bloco pronto: não ocupa espaço, nem com a linha de ações.
    private var isAwaitingFirstBlock: Bool {
        message.role == .agent && message.state == .streaming && message.text.isEmpty
            && message.attachmentList.isEmpty && message.contextSnapshot.isEmpty
    }
    private var isSpeaking: Bool { model.conversationActions.speakingMessage == message.id }
    private var speechLabel: String { isSpeaking ? "Parar leitura" : "Ouvir resposta" }

    var author: String {
        switch message.role {
        case .user: return "Você"
        case .system: return "Sessão"
        case .agent:
            guard let selection = message.selection else { return "Agente" }
            return model.authorLabel(selection)
        }
    }

    var body: some View {
        let _ = BodyCounter.hit("MessageView")
        if message.marker == .newProviderSession {
            // `/clear`: daqui para baixo o agente não vê o histórico anterior.
            HStack(spacing: Size.space3) {
                Rectangle().fill(Palette.separator).frame(height: 1)
                Text(message.text).type(Typo.metadata).foregroundStyle(Palette.textSecondary).fixedSize()
                Rectangle().fill(Palette.separator).frame(height: 1)
            }
            .padding(.vertical, Size.space2)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Nova sessão do agente: o histórico acima não é enviado")
            .accessibilityIdentifier("new-session-divider")
        } else if isAwaitingFirstBlock {
            EmptyView()
        } else if message.role == .system {
            VStack(alignment: .leading, spacing: Size.space1) {
                Text(author).type(Typo.caption).foregroundStyle(Palette.textSecondary)
                messageText
            }
        } else {
            if isUser {
                // Até 80% da coluna, lidos da própria rolagem: nenhuma mensagem mede a tela.
                content
                    .containerRelativeFrame(.horizontal, alignment: .trailing) { width, _ in width * 0.8 }
                    .frame(maxWidth: .infinity, alignment: .trailing)
            } else {
                content.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var content: some View {
        VStack(alignment: isUser ? .trailing : .leading, spacing: Size.space1) {
            if isUser {
                bodyContent
                    // A folga da altura de linha fica embaixo do texto; a diferença centraliza a pergunta.
                    .padding(.top, 14)
                    .padding(.bottom, Size.space3)
                    .padding(.horizontal, Size.space4)
                    .modifier(BubbleSurface())
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Você")
            } else {
                bodyContent
            }
            actionRow
                .animation(reduceMotion ? nil : .easeOut(duration: Tokens.Motion.feedback)) {
                    $0.opacity(hovering || focusedAction != nil ? 1 : 0.001)
                }
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .accessibilityElement(children: .contain)
        .contextMenu {
            Button("Copiar mensagem", action: copy).disabled(message.text.isEmpty)
            if model.conversationActions.canSpeak(message) { Button(speechLabel, action: speak) }
            messageActions
        }
        .accessibilityActions {
            Button("Copiar mensagem", action: copy).disabled(message.text.isEmpty)
            if model.conversationActions.canSpeak(message) { Button(speechLabel, action: speak) }
            messageActions
        }
        .confirmationDialog("Editar a partir daqui", isPresented: $confirmingEdit) {
            Button("Voltar só a conversa") { edit(revertingFiles: false) }
            Button("Voltar a conversa e os arquivos", role: .destructive) { edit(revertingFiles: true) }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Os arquivos voltam ao estado de antes desta mensagem. O estado atual fica guardado numa referência privada do Git.")
        }
    }

    @ViewBuilder private var messageText: some View {
        Group {
            if message.role == .agent {
                // A resposta do agente tem o formato detectado (markdown, texto puro, ...) e é renderizada de acordo.
                MessageContentView(text: message.text, messageID: message.id)
                    .type(Typo.answer)
                    .foregroundStyle(Palette.text)
                    .tint(Palette.link)
                    .textSelection(.enabled)
            } else {
                Text(LocalizedStringKey(message.text.isEmpty ? " " : message.text))
                    .type(message.role == .system ? Typo.body : Typo.question)
                    .foregroundStyle(isUser ? Palette.textEmphasis : Palette.textSecondary)
                    .tint(Palette.link)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .environment(\.allowsLocalMarkdownLinks, true)
        .environment(\.openURL, OpenURLAction { model.handleConversationLink($0, in: projection.id) ? .handled : .systemAction })
    }

    private var bodyContent: some View {
        VStack(alignment: .leading, spacing: Size.space1) {
            if isUser { stateBadge }
            messageText
            if !message.attachmentList.isEmpty { AttachmentGroup(attachments: message.attachmentList) }
            if !message.contextSnapshot.isEmpty {
                Text("Contexto enviado: " + message.contextSnapshot.map(\.title).joined(separator: ", "))
                    .type(Typo.caption).foregroundStyle(Palette.textSecondary)
            }
            if isUser, message.state == .failed || message.state == .cancelled {
                Button("Tentar novamente", systemImage: "arrow.clockwise") {
                    model.sessions.retry(projection.id, messageID: message.id)
                }
                .buttonStyle(WSButtonStyle(variant: .secondary))
            }
        }
    }

    private var actionRow: some View {
        HStack(spacing: Size.space1) {
            if !isUser { timestamp }
            if isUser { actionMenu }
            IconButton(symbol: "document.on.document", label: "Copiar mensagem", size: 24, action: copy)
                .focused($focusedAction, equals: .copy)
                .disabled(message.text.isEmpty)
            if isUser { timestamp }
            if model.conversationActions.canSpeak(message) {
                IconButton(symbol: isSpeaking ? "stop.fill" : "speaker.wave.2", label: speechLabel, size: 24, action: speak)
                    .focused($focusedAction, equals: .speech)
            }
            if !isUser { actionMenu }
        }
    }

    private var timestamp: some View {
        Text(message.createdAt.formatted(date: .abbreviated, time: .shortened))
            .type(Typo.caption).foregroundStyle(Palette.textTertiary)
    }

    @ViewBuilder private var actionMenu: some View {
        if hasActions {
            Menu { messageActions } label: {
                Image(systemName: "ellipsis").frame(width: 24, height: 24)
            }
            .clickableCursor()
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .foregroundStyle(Palette.textSecondary)
            .help("Ações da mensagem")
            .accessibilityLabel("Ações da mensagem de \(author)")
            .accessibilityIdentifier("message-actions")
            .focused($focusedAction, equals: .menu)
        }
    }

    // `message` é o que está na tela; as ações usam o texto inteiro, lido na hora.
    private func copy() { model.copyMessage(message, in: projection.id) }

    private func speak() { model.toggleSpeech(message, in: projection.id) }

    private func edit(revertingFiles: Bool) {
        Task { await model.editMessage(message.id, in: projection.id, revertingFiles: revertingFiles) }
    }

    private var hasActions: Bool {
        message.role == .user || (message.role == .agent && message.state == .completed)
    }

    /// Editar a partir de uma mensagem do usuário; fork e citar a partir de uma resposta.
    @ViewBuilder private var messageActions: some View {
        if message.role == .user {
            Button("Editar a partir daqui") {
                if model.workspace.canRevertFiles(projection.id, toBefore: message.id) {
                    confirmingEdit = true
                } else if model.sessions.editFromMessage(projection.id, messageID: message.id) {
                    model.focusComposerToken += 1
                }
            }
            .disabled(!model.sessions.canEditMessages(projection.id))
            if projection.thread.checkpoint(for: message.id) != nil {
                Button("Ver mudanças deste turno") { model.workspaceSheet = .changes(projection.id, .turn(message.id)) }
            }
        }
        if message.role == .agent, message.state == .completed {
            Button("Fork a partir daqui") { _ = model.sessions.fork(projection.id, from: message.id) }
            Button("Citar resposta") {
                model.sessions.quote(projection.id, messageID: message.id)
                model.focusComposerToken += 1
            }
        }
    }

    @ViewBuilder var stateBadge: some View {
        switch message.state {
        case .sending: Pill(text: "Enviando", symbol: "arrow.up.circle", tone: .busy)
        case .streaming: Pill(text: "Recebendo", symbol: "ellipsis", tone: .busy)
        case .failed: Pill(text: "Falhou", symbol: "xmark", tone: .error)
        case .cancelled: Pill(text: "Interrompida", symbol: "stop.fill", tone: .neutral)
        case .completed: EmptyView()
        }
    }
}

/// Aprovação pedida pelo runtime: mostra o alvo e exige decisão explícita.
struct ApprovalCard: View {
    @Environment(AppModel.self) private var model
    let sessionID: SessionID
    let approval: ApprovalRequest
    /// Subagente que pediu a aprovação, quando não é o agente principal.
    var subagentName: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space3) {
            Label(subagentName.map { "Aprovação necessária · subagente \($0)" } ?? "Aprovação necessária",
                  systemImage: "hand.raised.fill").type(Typo.bodyEmphasis).foregroundStyle(Palette.approval)
            Text(LocalizedStringKey(approval.summary)).type(Typo.body).foregroundStyle(Palette.text).textSelection(.enabled)
            if let detail = approval.detail {
                Text(detail).type(Typo.codeBlock, monospaced: true).foregroundStyle(Palette.textSecondary).textSelection(.enabled)
            }
            if model.sessions.info(sessionID)?.isRefining == true {
                Label("A sessão está em refinamento. Se aprovado, este comando pode alterar arquivos do projeto.", systemImage: "exclamationmark.triangle")
                    .type(Typo.caption).foregroundStyle(Palette.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: Size.space2) {
                Button("Aprovar") { Task { await model.sessions.respond(sessionID, approval: approval, decision: .approve) } }
                    .buttonStyle(WSButtonStyle(variant: .primary))
                if approval.allowsSessionApproval != false {
                    Button("Aprovar nesta sessão") { Task { await model.sessions.respond(sessionID, approval: approval, decision: .approveForSession) } }
                        .buttonStyle(WSButtonStyle(variant: .secondary))
                }
                Button("Recusar") { Task { await model.sessions.respond(sessionID, approval: approval, decision: .decline) } }
                    .buttonStyle(WSButtonStyle(variant: .destructive))
            }
            Text("Ou escreva no compositor: enviar recusa e manda o texto como orientação.")
                .type(Typo.caption).foregroundStyle(Palette.textSecondary)
        }
        .padding(Size.space4)
        .background(RoundedRectangle(cornerRadius: Size.radiusCard).fill(Palette.approvalSurface))
        .accessibilityElement(children: .contain)
    }
}

/// Itens de contexto da sessão, com comentários e remoção.
struct ContextStrip: View {
    @Environment(AppModel.self) private var model
    let session: AgentSession
    /// Vive mesmo com a faixa vazia: o que já estava nela ao abrir a sessão aparece direto.
    @State private var entrances = EntranceMemory()

    var body: some View {
        let _ = entrances.track(session.context.map { "\($0.id)" })
        if !session.context.isEmpty { strip.environment(\.entranceMemory, entrances) }
    }

    private var strip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 0) {
                ForEach(Array(session.context.enumerated()), id: \.element.id) { index, item in
                    if index > 0 { Rectangle().fill(Palette.separator).frame(width: 1, height: 20) }
                    ContextChip(item: item, sourceName: item.source.map(model.displayName),
                                onRemove: { model.sessions.removeContext(session.id, item.id) },
                                onComment: { model.sessions.setComment(session.id, itemID: item.id, $0) })
                        .entrance(key: "\(item.id)")
                }
            }
        }
        .scrollIndicators(.never)
        .padding(.horizontal, Size.space2)
        .padding(.vertical, 7)
        .frame(minHeight: 46)
        .background(RoundedRectangle(cornerRadius: Size.radiusCard).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: Size.radiusCard).strokeBorder(Palette.separator))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Contexto da sessão, \(session.context.count) \(session.context.count == 1 ? "item" : "itens")")
    }
}

struct ContextChip: View {
    let item: ContextItem
    let sourceName: String?
    let onRemove: () -> Void
    var onComment: ((String) -> Void)? = nil
    @State private var hovering = false

    var body: some View {
        HStack(spacing: Size.space2) {
            Image(systemName: item.kind.symbol).font(.system(size: Size.iconSmall)).foregroundStyle(Palette.text)
            Text(item.title).type(Typo.body).foregroundStyle(item.isAvailable ? Palette.text : Palette.textSecondary).lineLimit(1)
            if !item.isAvailable {
                Pill(text: "Indisponível", symbol: "exclamationmark.triangle", tone: .warning).help(item.unavailableReason ?? "")
            }
            if item.kind == .quote, let onComment {
                TextField("Comentário", text: Binding(get: { item.comment ?? "" }, set: { onComment($0) }))
                    .textFieldStyle(.plain)
                    .type(Typo.metadata)
                    .frame(minWidth: 80, maxWidth: 200)
                    .accessibilityLabel("Comentário sobre a citação")
            }
            Button(action: onRemove) {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Palette.textSecondary)
                    .frame(width: 18, height: 18).contentShape(Rectangle())
            }
            .clickableCursor()
            .buttonStyle(.plain)
            .opacity(hovering ? 1 : 0.6)
            .focusRing(radius: 4)
            .help("Remover \(item.title) do contexto")
            .accessibilityLabel("Remover \(item.title) do contexto")
        }
        .padding(.horizontal, 12)
        .frame(minHeight: Size.controlMinHeight)
        .background(RoundedRectangle(cornerRadius: 6).fill(hovering ? Palette.hover : .clear))
        .onHover { hovering = $0 }
        .help([item.kind.label, sourceName, item.scope.map { String($0.prefix(300)) }].compactMap { $0 }.joined(separator: " · "))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(item.kind.label): \(item.title)\(sourceName.map { ", origem \($0)" } ?? "")")
    }
}

/// Objetivo de `/goal` em andamento ou concluído.
struct GoalStrip: View {
    let goal: SessionGoal

    var body: some View {
        HStack(spacing: Size.space2) {
            Image(systemName: goal.status == .complete ? "checkmark.seal" : "scope")
                .foregroundStyle(goal.status == .complete ? Palette.success : Palette.accent)
            Text("Objetivo · \(goal.status.label)").type(Typo.metadata).foregroundStyle(Palette.textSecondary)
            Text(goal.objective).type(Typo.body).foregroundStyle(Palette.text).lineLimit(2)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Objetivo \(goal.status.label.lowercased()): \(goal.objective)")
        .accessibilityIdentifier("session-goal")
    }
}
