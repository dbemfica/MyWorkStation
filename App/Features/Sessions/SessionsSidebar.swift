import SwiftUI
import Domain
import Application

/// Painel de sessões: tarefa primeiro, depois agente, projeto e estado.
struct SessionsSidebar: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    /// Em que seção cada sessão já apareceu, para a que muda de lugar surgir no novo.
    @State private var entrances = EntranceMemory()

    var body: some View {
        let _ = BodyCounter.hit("SessionsSidebar")
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: "My Workstation").font(.system(size: 20, weight: .bold)).lineLimit(1).minimumScaleFactor(0.8)
                .padding(.horizontal, Size.space4)
                .padding(.top, Size.space2)
                .padding(.bottom, Size.space4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .bottom) { Rectangle().fill(Palette.separator).frame(height: 1) }
                .accessibilityAddTraits(.isHeader)

            HStack {
                Text(UIText(.sessionSessions)).type(Typo.body).foregroundStyle(Palette.text).lineLimit(1).minimumScaleFactor(0.85)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                IconButton(symbol: "sidebar.left", label: UIText(.sessionHideSessions), size: 28) {
                    model.updatePreferences { $0.sidebarCollapsed = true }
                }
                IconButton(symbol: "folder.badge.plus", label: UIText(.sessionNewProject), size: 28, tint: Palette.text) {
                    model.workspaceSheet = .newProject
                }
                IconButton(symbol: "plus", label: UIText(.sessionNewSession), size: 28, tint: Palette.text) { model.requestNewSession() }
            }
            .padding(.leading, 14)
            .padding(.trailing, Size.space1)
            .padding(.vertical, Size.space2)

            SessionFilterBar()
                .padding(.horizontal, Size.space2)
                .padding(.bottom, Size.space2)

            if model.sessionFilter.isActive {
                organizedList
            } else {
                sessionList
            }
        }
        // A largura do painel muda na hora; só o conteúdo surge.
        .entrance(key: PanelEntrance.sidebar, lift: 0)
        .background(Palette.sidebar)
        .alert(UIText(.sessionDeleteSession), isPresented: Binding(
            get: { model.sessionToDelete != nil },
            set: { if !$0 { model.sessionToDelete = nil } }
        ), presenting: model.sessionToDelete) { session in
            Button(UIText(.commonCancel), role: .cancel) {}
            Button(UIText(.sessionDelete), role: .destructive) { model.deleteConfirmedSession() }
        } message: { session in
            Text(UIText { [title = session.titleText] text in .sessionDeleteQuestion(title: text(UIText(title))) })
        }
    }

    /// Lista com filtro: seções do organizador e "Trabalhando" na base.
    private var organizedList: some View {
        let sections = model.sessions.visibleSections(filter: model.sessionFilter)
        return GeometryReader { viewport in
            ScrollView {
                VStack(alignment: .leading, spacing: Size.space2) {
                    ForEach(sections) { section in
                        // Empurra "Trabalhando" para a base da sidebar quando a lista não a preenche.
                        if section.kind == .working { Spacer(minLength: 0) }
                        Text(section.title).type(Typo.caption).foregroundStyle(Palette.textSecondary)
                            .padding(.horizontal, Size.space2)
                            .padding(.top, Size.space2)
                            .accessibilityAddTraits(.isHeader)
                        sessionRows(section.sessions)
                    }
                    if sections.isEmpty {
                        EmptyState(message: UIText(.sessionNoSessionsFound), detail: UIText(.sessionAdjustTheSearchOrTheFilters))
                            .padding(.horizontal, Size.space3)
                    }
                }
                .padding(.horizontal, 7)
                .padding(.bottom, Size.space3)
                .frame(minHeight: viewport.size.height, alignment: .top)
            }
            // Sem memória, as linhas aparecem direto: esta lista muda a cada letra da busca.
            .environment(\.entranceMemory, nil)
            .accessibilityLabel(UIText(.sessionAgentSessions))
        }
    }

    private var sessionList: some View {
        let order = model.sessions.sidebarOrder()
        for session in order.idle { entrances.place("\(session.id)", at: "idle") }
        for session in order.working { entrances.place("\(session.id)", at: "working") }

        return GeometryReader { viewport in
            ScrollView {
                VStack(spacing: 0) {
                    sessionRows(order.idle, in: "idle")
                    if order.idle.isEmpty && order.working.isEmpty {
                        EmptyState(message: UIText(.sessionNoSessions), detail: UIText(.sessionUseNewSessionToStart))
                            .padding(.horizontal, Size.space3)
                    }
                    Spacer(minLength: order.working.isEmpty || order.idle.isEmpty ? 0 : Size.space1)
                    if !order.working.isEmpty {
                        Text(UIText(.sessionWorking)).type(Typo.caption).foregroundStyle(Palette.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, Size.space2)
                            .accessibilityAddTraits(.isHeader)
                    }
                    sessionRows(order.working, in: "working")
                }
                .padding(.horizontal, 7)
                .padding(.bottom, Size.space3)
                .frame(minHeight: viewport.size.height)
            }
            .environment(\.entranceMemory, entrances)
            .accessibilityLabel(UIText(.sessionAgentSessions))
        }
    }

    private func sessionRows(_ sessions: [AgentSession], in section: String = "") -> some View {
        let colors = model.sessions.projectColors
        return LazyVStack(spacing: Size.space1) {
            ForEach(sessions) { session in
                SessionRow(
                    session: session,
                    projection: model.sessions.projection(session.id),
                    projectColor: session.projectID.flatMap { colors[$0] },
                    agentName: model.agentLabel(session.selection.account),
                    isSelected: model.connectors.destination == .agents && model.sessions.selectedSessionID == session.id,
                    connection: model.sessionConnection(for: session),
                    onSelect: {
                        model.sessions.selectedSessionID = session.id
                        model.connectors.navigate(to: .agents)
                        model.scheduleSave()
                    }
                )
                .contextMenu {
                    Button(UIText(.sessionSessionDetails158)) { model.showDetails(of: session.id) }
                    Button(UIText(.sessionViewInGit)) { Task { await model.openGit(for: session.id) } }
                        .disabled(!model.canOpenGit(session))
                    Divider()
                    Button(UIText(.sessionOpenBeside)) { model.openBeside(session.id) }
                        .disabled(model.sessions.selectedSessionID == session.id)
                    Button(UIText(.sessionOpenInNewWindow)) { openWindow(id: "session", value: session.id) }
                    Divider()
                    Button(UIText(.sessionRestartAgentSession)) {
                        if model.sessions.restartAgentSession(session.id) {
                            model.showToast(UIText(.sessionTheNextTurnReopensTheAgent))
                        }
                    }
                    .disabled(!model.sessions.canRestartAgentSession(session.id))
                    Divider()
                    SessionOrganizationMenu(session: session)
                    Divider()
                    Button(UIText(.sessionDeleteSession164), role: .destructive) { model.sessionToDelete = session }
                }
                .entrance(key: EntranceMemory.key("\(session.id)", at: section), lift: 0)
                // As ações principais do menu, sem depender do botão direito.
                .accessibilityActions {
                    Button(UIText(.sessionSessionDetails)) { model.showDetails(of: session.id) }
                    if model.canOpenGit(session) { Button(UIText(.sessionViewInGit)) { Task { await model.openGit(for: session.id) } } }
                    Button(UIText(.sessionDeleteSession167)) { model.sessionToDelete = session }
                }
            }
        }
    }
}

struct SessionRow: View {
    /// Resumo da sessão; o status e a duração vêm da projeção.
    let session: AgentSession
    let projection: SessionProjection?
    /// Cor do projeto; `nil` na sessão sem projeto.
    let projectColor: ProjectColor?
    let agentName: UIText
    let isSelected: Bool
    var connection: SessionBadgeConnection?
    let onSelect: () -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var status: SessionCardStatus? { projection?.cardStatus(now: Date(), connection: connection) }
    private var statusDescription: UIText { status?.label ?? session.status.label }

    var body: some View {
        let status = status
        let reference = SessionReferenceLine(projection?.references ?? [])
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: Size.space1) {
                HStack(spacing: Size.space2) {
                    if let projectColor { ProjectColorDot(color: projectColor) }
                    Text(session.projectText).type(Typo.metadata).foregroundStyle(Palette.textSecondary).lineLimit(1)
                    Spacer(minLength: 0)
                    if let status { SessionCardStatusView(status: status) }
                }
                Text(session.titleText).type(Typo.bodyEmphasis).foregroundStyle(Palette.text).lineLimit(1)
                HStack(spacing: Size.space2) {
                    referenceLabel(reference)
                    Spacer(minLength: 0)
                    agentIcon
                }
            }
            .padding(.vertical, 9)
            .padding(.horizontal, Size.space3)
            .frame(maxWidth: .infinity, minHeight: Size.sessionRowHeight, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 10).fill(isSelected ? Palette.selection : hovering ? Palette.hover : .clear)
                    .animation(reduceMotion ? nil : .easeOut(duration: Tokens.Motion.feedback), value: hovering)
            }
            .contentShape(Rectangle())
        }
        .clickableCursor()
        .buttonStyle(.plain)
        .focusRing(radius: 10)
        .help(UIText(session.titleText))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(UIText.joined([UIText(session.titleText), agentName, session.projectText, statusDescription, reference.spoken], separator: ", "))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .onHover { hovering = $0 }
    }

    private func referenceLabel(_ reference: SessionReferenceLine) -> some View {
        HStack(spacing: Size.space1) {
            if let asset = reference.iconAsset {
                Image(appAsset: asset).renderingMode(.template).resizable().scaledToFit().frame(width: 12, height: 12)
            }
            Text(reference.text).lineLimit(1).truncationMode(.tail)
            if let counter = reference.counter { Text(counter).fixedSize() }
        }
        .type(Typo.metadata)
        .foregroundStyle(Palette.textSecondary)
        .help(reference.text)
    }

    @ViewBuilder private var agentIcon: some View {
        if let asset = ModelProviderIcon.asset(for: session.selection.providerID) {
            ModelProviderIcon(asset: asset)
        } else {
            Image(systemName: "person.crop.circle").font(.system(size: 15)).accessibilityHidden(true)
        }
    }
}
