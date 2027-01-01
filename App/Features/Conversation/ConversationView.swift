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
                        InlineNotice(tone: .error, title: UIText(error.shownMessage), detail: error.shownRecovery.map { UIText($0) }) {
                            IconButton(symbol: "xmark", label: UIText(.conversationDismissNotice), size: 28) { model.sessions.clearError(session.id) }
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
            .interfaceSheet(isPresented: Binding(get: { model.isStashPresented }, set: { model.isStashPresented = $0 })) {
                StashListView(sessionID: session.id)
            }
        } else {
            VStack(spacing: Size.space4) {
                EmptyState(message: UIText(.conversationNoSessionSelected), detail: UIText(.conversationCreateSessionHint))
                Button(UIText(.conversationNewSession), systemImage: "plus") { model.requestNewSession() }.buttonStyle(WSButtonStyle(variant: .primary))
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
                Text(session.titleText).type(Typo.conversationTitle).foregroundStyle(Palette.textEmphasis)
                    .lineLimit(1).truncationMode(.tail)
                    .help(UIText(session.titleText))
                    .accessibilityAddTraits(.isHeader)
                HStack(spacing: Size.space2) {
                    StatusGlyph(symbol: session.status.symbol, tone: session.status.tone.calm)
                    Text(meta).type(Typo.sessionInfo).foregroundStyle(Palette.textSecondary).lineLimit(1)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(UIText.joined([session.projectText, agentName, session.status.label], separator: ", "))
            }
            .layoutPriority(-1)
            Spacer(minLength: 0)
            if let worktree = session.worktree {
                Pill(text: .verbatim(worktree.branch), symbol: "arrow.triangle.branch")
                    .help(UIText(.conversationWorktreePath(path: worktree.path)))
                    .accessibilityLabel(UIText(.conversationWorktreeBranch(branch: worktree.branch)))
            }
            LinkedPullRequestPill(session: session)
            IconButton(symbol: "sidebar.right", label: model.panels.state(for: session.id).isVisible ? UIText(.conversationHideSidePanel) : UIText(.conversationShowSidePanel),
                       size: Size.conversationControl) { model.toggleSidePanel() }
                .accessibilityIdentifier("side-panel-toggle")
            IconButton(symbol: "info.circle", label: UIText(.conversationSessionDetails), size: Size.conversationControl) { model.showDetails(of: session.id) }
            Menu {
                Button(UIText(.conversationRenameMenu)) { newTitle = model.text(UIText(session.titleText)); renaming = true }
                Button(UIText(.conversationSessionDetailsMenu)) { model.showDetails(of: session.id) }
                if session.projectID == nil {
                    Button(UIText(.conversationChooseFolderMenu)) { chooseFolder() }
                }
                Divider()
                if session.workingDirectory != nil {
                    Button(UIText(.conversationSessionChangesMenu)) { model.workspaceSheet = .changes(session.id, .session) }
                    Button(UIText(.conversationUncommittedChangesMenu)) { model.workspaceSheet = .changes(session.id, .uncommitted) }
                    Button(UIText(.conversationCommitMenu)) { model.workspaceSheet = .commit(session.id) }
                        .disabled(session.status.isActive)
                    Button(UIText(.conversationPushBranchMenu)) {
                        Task {
                            if !(await model.workspace.requestPush(session.id)) {
                                model.showToast(UIText(.conversationPushNotPrepared))
                            }
                        }
                    }
                    Button(UIText(.conversationOpenPullRequestMenu)) { model.workspaceSheet = .pullRequest(session.id) }
                    Divider()
                }
                if session.status == .paused {
                    Button(UIText(.conversationResumeSession)) { model.sessions.resume(session.id) }
                } else if !session.status.isActive {
                    Button(UIText(.conversationPauseSession)) { model.sessions.pause(session.id) }
                }
                Divider()
                Button(UIText(.conversationDeleteSession), role: .destructive) { model.sessions.deleteSession(session.id) }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: Size.iconSmall)).foregroundStyle(Palette.textSecondary)
                    .frame(width: Size.conversationControl, height: Size.conversationControl)
            }
            .clickableCursor()
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(UIText(.conversationSessionOptions))
            .accessibilityLabel(UIText(.conversationSessionOptions))
        }
        .padding(.bottom, Size.space3)
        .alert(UIText(.conversationRenameSession), isPresented: $renaming) {
            TextField(UIText(.conversationTaskTitle), text: $newTitle)
            Button(UIText(.commonCancel), role: .cancel) {}
            Button(UIText(.conversationRename)) { model.sessions.rename(session.id, title: newTitle) }
        }
    }

    var agentName: UIText {
        model.agentLabel(session.selection.account)
    }

    var meta: UIText {
        .joined([session.projectText, agentName, session.runtimeInfo?.model.map(UIText.verbatim),
                 session.status == .available ? nil : session.status.label])
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = model.text(UIText(.conversationChoose))
        panel.message = model.text(UIText(.conversationChooseFolderMessage))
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
    var viewportWidth: CGFloat
    var offset: CGFloat? { distanceFromBottom.isFinite ? contentHeight - viewportHeight - distanceFromBottom : nil }

    init(_ geometry: ScrollGeometry, following: Bool) {
        distanceFromBottom = geometry.contentSize.height - geometry.contentOffset.y - geometry.containerSize.height
        contentHeight = geometry.contentSize.height
        viewportHeight = geometry.containerSize.height
        viewportWidth = geometry.containerSize.width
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
    /// Trecho final montado como uma linha só da pilha preguiçosa.
    @State private var tail = ThreadTail()

    var body: some View {
        let _ = BodyCounter.hit("ThreadView")
        if let timeline = projection.timeline { history(timeline) }
    }

    private func history(_ timeline: SessionTimeline) -> some View {
        let thread = projection.thread
        fades.seed(timeline.openingMessages)
        entrances.seed { timeline.openingKeys.union(ThreadEntrance.openCards(projection)) }
        let ids = timeline.blockIDs
        let start = tail.start(of: ids, following: nearBottom, texts: timeline.unobservedTexts)
        return ScrollView {
            // A linha de ações, com 28 pt no pé de cada mensagem, completa os 40 pt entre pergunta e resposta.
            VStack(alignment: .leading, spacing: Size.conversationGap) {
                LazyVStack(alignment: .leading, spacing: Size.conversationGap) {
                    rows(ids.prefix(start), in: timeline)
                    // Uma linha só, mais alta que a janela: no fim da conversa, é a única da pilha à vista.
                    VStack(alignment: .leading, spacing: Size.conversationGap) {
                        if thread.isEmpty {
                            EmptyState(message: UIText(.conversationEmpty))
                        }
                        rows(ids.suffix(from: start), in: timeline)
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
                    }
                }
                // Fora da pilha: como última linha, à vista, ele a fazia descartar a linha mais alta que a janela.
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
        .accessibilityLabel(UIText(.conversationHistory))
        .onScrollGeometryChange(for: ScrollMetrics.self) { [nearBottom] geo in
            ScrollMetrics(geo, following: nearBottom)
        } action: { _, metrics in
            let isNear = follow.value.update(distanceFromBottom: metrics.distanceFromBottom, contentHeight: metrics.contentHeight,
                                             viewportHeight: metrics.viewportHeight, viewportWidth: metrics.viewportWidth)
            if let offset = metrics.offset { follow.offset = offset }
            glide.moved(to: isNear ? metrics.offset : nil, viewport: metrics.viewportHeight)
            show(isNear)
            // Presa ao fim, a rolagem não acompanha a troca de altura quando a janela muda de largura.
            if follow.value.needsEnd { position.scrollTo(edge: .bottom) }
            if follow.value.widthChanged { follow.settle { show($0) } }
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
                    Button(UIText(.conversationGoToEnd), systemImage: "arrow.down") {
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

    private func rows(_ ids: ArraySlice<String>, in timeline: SessionTimeline) -> some View {
        ForEach(ids, id: \.self) { id in
            // Uma única view por linha: a pilha preguiçosa conta e mede as linhas sem montar todas.
            VStack(alignment: .leading, spacing: 0) {
                if let node = timeline.block(id) {
                    ConversationBlockView(node: node, timeline: timeline, projection: projection)
                }
            }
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
    private var settling: Task<Void, Never>?

    /// Avisa se a conversa está no fim quando a largura para de mudar.
    func settle(_ action: @escaping @MainActor (Bool) -> Void) {
        settling?.cancel()
        settling = Task { [weak self] in
            try? await Task.sleep(for: ScrollFollow.widthSettling)
            guard !Task.isCancelled, let self else { return }
            action(value.settle())
        }
    }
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
        AccessibilityNotification.Announcement(model.text(text)).post()
    }

    private func announce(old: [String: ActivityItem.State], new: [String: ActivityItem.State]) {
        for (id, state) in new where old[id] != state {
            guard let item = timeline.activity(id)?.item, item.isUserCommand || !model.preferences.hideToolCalls else { continue }
            let text: UIText
            switch state {
            case .running: text = UIText(.conversationCommandStarted(title: item.title))
            case .completed: text = UIText(.conversationCommandCompleted(title: item.title))
            case .failed: text = UIText(item.exitCode.map { .conversationCommandFailedWithCode(title: item.title, code: "\($0)") }
                                        ?? .conversationCommandFailed(title: item.title))
            case .declined: text = UIText(.conversationCommandStopped(title: item.title))
            }
            AccessibilityNotification.Announcement(model.text(text)).post()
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
    private var speechLabel: UIText { isSpeaking ? UIText(.conversationStopReading) : UIText(.conversationListenToResponse) }

    var author: UIText {
        switch message.role {
        case .user: return UIText(.conversationYou)
        case .system: return UIText(.conversationSession)
        case .agent:
            guard let selection = message.selection else { return UIText(.conversationAgent) }
            return model.authorLabel(selection)
        }
    }

    var body: some View {
        let _ = BodyCounter.hit("MessageView")
        if message.marker == .newProviderSession {
            // `/clear`: daqui para baixo o agente não vê o histórico anterior.
            HStack(spacing: Size.space3) {
                Rectangle().fill(Palette.separator).frame(height: 1)
                Text(UIText(.conversationNewSession)).type(Typo.metadata).foregroundStyle(Palette.textSecondary).fixedSize()
                Rectangle().fill(Palette.separator).frame(height: 1)
            }
            .padding(.vertical, Size.space2)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(UIText(.conversationNewProviderSessionSpoken))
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
                    .accessibilityLabel(UIText(.conversationYou))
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
            Button(UIText(.conversationCopyMessage), action: copy).disabled(message.text.isEmpty)
            if model.conversationActions.canSpeak(message) { Button(speechLabel, action: speak) }
            messageActions
        }
        .accessibilityActions {
            Button(UIText(.conversationCopyMessage), action: copy).disabled(message.text.isEmpty)
            if model.conversationActions.canSpeak(message) { Button(speechLabel, action: speak) }
            messageActions
        }
        .confirmationDialog(UIText(.conversationEditFromHere), isPresented: $confirmingEdit) {
            Button(UIText(.conversationRevertConversationOnly)) { edit(revertingFiles: false) }
            Button(UIText(.conversationRevertConversationAndFiles), role: .destructive) { edit(revertingFiles: true) }
            Button(UIText(.commonCancel), role: .cancel) {}
        } message: {
            Text(UIText(.conversationRevertExplanation))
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
                Text(plainText)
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

    /// O texto da pessoa e o aviso do app aceitam a mesma marcação. Passar o texto como chave o traduziria.
    private var plainText: AttributedString {
        let text = message.role == .system ? message.notice.map { model.text(UIText($0)) } ?? message.text : message.text
        return MarkdownInline.attributed(text.isEmpty ? " " : text)
    }

    private var bodyContent: some View {
        VStack(alignment: .leading, spacing: Size.space1) {
            if isUser { stateBadge }
            messageText
            if !message.attachmentList.isEmpty { AttachmentGroup(attachments: message.attachmentList) }
            if !message.contextSnapshot.isEmpty {
                Text(UIText { [items = message.contextSnapshot.map(\.titleText)] text in
                    .conversationContextSent(items: items.map { text($0) }.joined(separator: ", "))
                })
                    .type(Typo.caption).foregroundStyle(Palette.textSecondary)
            }
            if isUser, message.state == .failed || message.state == .cancelled {
                Button(UIText(.conversationTryAgain), systemImage: "arrow.clockwise") {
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
            IconButton(symbol: "document.on.document", label: UIText(.conversationCopyMessage), size: 24, action: copy)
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
        Text(UIText.dateTime(message.createdAt))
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
            .help(UIText(.conversationMessageActions))
            .accessibilityLabel(UIText { [author = author] text in .conversationMessageActionsOf(author: text(author)) })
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
            Button(UIText(.conversationEditFromHere)) {
                if model.workspace.canRevertFiles(projection.id, toBefore: message.id) {
                    confirmingEdit = true
                } else if model.sessions.editFromMessage(projection.id, messageID: message.id) {
                    model.focusComposerToken += 1
                }
            }
            .disabled(!model.sessions.canEditMessages(projection.id))
            if projection.thread.checkpoint(for: message.id) != nil {
                Button(UIText(.conversationShowTurnChanges)) { model.workspaceSheet = .changes(projection.id, .turn(message.id)) }
            }
        }
        if message.role == .agent, message.state == .completed {
            Button(UIText(.conversationForkFromHere)) { _ = model.sessions.fork(projection.id, from: message.id) }
            Button(UIText(.conversationQuoteResponse)) {
                model.sessions.quote(projection.id, messageID: message.id)
                model.focusComposerToken += 1
            }
        }
    }

    @ViewBuilder var stateBadge: some View {
        switch message.state {
        case .sending: Pill(text: UIText(.conversationSending), symbol: "arrow.up.circle", tone: .busy)
        case .streaming: Pill(text: UIText(.conversationReceiving), symbol: "ellipsis", tone: .busy)
        case .failed: Pill(text: UIText(.activityStateFailed), symbol: "xmark", tone: .error)
        case .cancelled: Pill(text: UIText(.conversationInterrupted), symbol: "stop.fill", tone: .neutral)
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
            Label(subagentName.map { UIText(.conversationApprovalRequiredSubagent(value: $0)) } ?? UIText(.conversationApprovalRequired),
                  systemImage: "hand.raised.fill").type(Typo.bodyEmphasis).foregroundStyle(Palette.approval)
            Text(MarkdownInline.attributed(model.text(UIText(approval.shownSummary)))).type(Typo.body).foregroundStyle(Palette.text).textSelection(.enabled)
            if let detail = approval.detail {
                Text(detail).type(Typo.codeBlock, monospaced: true).foregroundStyle(Palette.textSecondary).textSelection(.enabled)
            }
            if model.sessions.info(sessionID)?.isRefining == true {
                Label(UIText(.conversationApprovalDuringRefinement), systemImage: "exclamationmark.triangle")
                    .type(Typo.caption).foregroundStyle(Palette.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: Size.space2) {
                Button(UIText(.conversationApprove)) { Task { await model.sessions.respond(sessionID, approval: approval, decision: .approve) } }
                    .buttonStyle(WSButtonStyle(variant: .primary))
                if approval.allowsSessionApproval != false {
                    Button(UIText(.conversationApproveForSession)) { Task { await model.sessions.respond(sessionID, approval: approval, decision: .approveForSession) } }
                        .buttonStyle(WSButtonStyle(variant: .secondary))
                }
                Button(UIText(.conversationDecline)) { Task { await model.sessions.respond(sessionID, approval: approval, decision: .decline) } }
                    .buttonStyle(WSButtonStyle(variant: .destructive))
            }
            Text(UIText(.conversationApprovalHint))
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
        .accessibilityLabel(UIText(.conversationSessionContext(count: session.context.count)))
    }
}

struct ContextChip: View {
    let item: ContextItem
    let sourceName: String?
    let onRemove: () -> Void
    var onComment: ((String) -> Void)? = nil
    @State private var hovering = false

    private var spokenLabel: UIText {
        UIText { [kind = item.kind.label, title = item.titleText, sourceName] text in
            if let sourceName { .conversationContextItemFrom(kind: text(kind), title: text(title), source: sourceName) }
            else { .conversationContextItem(kind: text(kind), title: text(title)) }
        }
    }

    var body: some View {
        HStack(spacing: Size.space2) {
            Image(systemName: item.kind.symbol).font(.system(size: Size.iconSmall)).foregroundStyle(Palette.text)
            Text(item.titleText).type(Typo.body).foregroundStyle(item.isAvailable ? Palette.text : Palette.textSecondary).lineLimit(1)
            if !item.isAvailable {
                Pill(text: UIText(.commonUnavailable), symbol: "exclamationmark.triangle", tone: .warning).help(item.unavailableReason ?? "")
            }
            if item.kind == .quote, let onComment {
                TextField(UIText(.conversationComment), text: Binding(get: { item.comment ?? "" }, set: { onComment($0) }))
                    .textFieldStyle(.plain)
                    .type(Typo.metadata)
                    .frame(minWidth: 80, maxWidth: 200)
                    .accessibilityLabel(UIText(.conversationQuoteComment))
            }
            Button(action: onRemove) {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Palette.textSecondary)
                    .frame(width: 18, height: 18).contentShape(Rectangle())
            }
            .clickableCursor()
            .buttonStyle(.plain)
            .opacity(hovering ? 1 : 0.6)
            .focusRing(radius: 4)
            .help(UIText { [title = item.titleText] text in .conversationRemoveFromContext(title: text(title)) })
            .accessibilityLabel(UIText { [title = item.titleText] text in .conversationRemoveFromContext(title: text(title)) })
        }
        .padding(.horizontal, 12)
        .frame(minHeight: Size.controlMinHeight)
        .background(RoundedRectangle(cornerRadius: 6).fill(hovering ? Palette.hover : .clear))
        .onHover { hovering = $0 }
        .help(UIText.joined([item.kind.label, sourceName.map(UIText.verbatim), item.scope.map { .verbatim(String($0.prefix(300))) }]))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(spokenLabel)
    }
}

/// Objetivo de `/goal` em andamento ou concluído.
struct GoalStrip: View {
    let goal: SessionGoal

    var body: some View {
        HStack(spacing: Size.space2) {
            Image(systemName: goal.status == .complete ? "checkmark.seal" : "scope")
                .foregroundStyle(goal.status == .complete ? Palette.success : Palette.accent)
            Text(UIText { [label = goal.status.label] text in .conversationGoalStatus(label: text(label)) }).type(Typo.metadata).foregroundStyle(Palette.textSecondary)
            Text(goal.objective).type(Typo.body).foregroundStyle(Palette.text).lineLimit(2)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(UIText { [goal] text in .conversationGoalSpoken(status: text(goal.status.inlineLabel), objective: goal.objective) })
        .accessibilityIdentifier("session-goal")
    }
}
