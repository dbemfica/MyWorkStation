import SwiftUI
import Domain
import Application

/// Painel de sessões: tarefa primeiro, depois agente, projeto e estado.
struct SessionsSidebar: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @State private var subagentToShow: SubagentRef?

    var body: some View {
        let _ = BodyCounter.hit("SessionsSidebar")
        VStack(alignment: .leading, spacing: 0) {
            Text("My Workstation").font(.system(size: 20, weight: .bold)).lineLimit(1).minimumScaleFactor(0.8)
                .padding(.horizontal, Size.space4)
                .padding(.top, Size.space2)
                .padding(.bottom, Size.space4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .bottom) { Rectangle().fill(Palette.separator).frame(height: 1) }
                .accessibilityAddTraits(.isHeader)

            HStack {
                Text("Sessões").type(Typo.body).foregroundStyle(Palette.text).lineLimit(1).minimumScaleFactor(0.85)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                IconButton(symbol: "sidebar.left", label: "Ocultar sessões", size: 28) {
                    model.updatePreferences { $0.sidebarCollapsed = true }
                }
                IconButton(symbol: "folder.badge.plus", label: "Novo projeto", size: 28, tint: Palette.text) {
                    model.workspaceSheet = .newProject
                }
                IconButton(symbol: "plus", label: "Nova sessão", size: 28, tint: Palette.text) { model.requestNewSession() }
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
        .background(Palette.sidebar)
        .sheet(item: $subagentToShow) { ref in
            SubagentSheet(ref: ref)
        }
        .alert("Excluir sessão?", isPresented: Binding(
            get: { model.sessionToDelete != nil },
            set: { if !$0 { model.sessionToDelete = nil } }
        ), presenting: model.sessionToDelete) { session in
            Button("Cancelar", role: .cancel) {}
            Button("Excluir", role: .destructive) { model.deleteConfirmedSession() }
        } message: { session in
            Text("Tem certeza de que deseja excluir a sessão “\(session.title)”?")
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
                        EmptyState(message: "Nenhuma sessão encontrada.", detail: "Ajuste a busca ou os filtros.")
                            .padding(.horizontal, Size.space3)
                    }
                }
                .padding(.horizontal, 7)
                .padding(.bottom, Size.space3)
                .frame(minHeight: viewport.size.height, alignment: .top)
            }
            .accessibilityLabel("Sessões de agentes")
        }
    }

    private var sessionList: some View {
        let order = model.sessions.sidebarOrder()

        return GeometryReader { viewport in
            ScrollView {
                VStack(spacing: 0) {
                    sessionRows(order.idle)
                    if order.idle.isEmpty && order.working.isEmpty {
                        EmptyState(message: "Nenhuma sessão.", detail: "Use Nova sessão para começar.")
                            .padding(.horizontal, Size.space3)
                    }
                    Spacer(minLength: order.working.isEmpty || order.idle.isEmpty ? 0 : Size.space1)
                    if !order.working.isEmpty {
                        Text("Trabalhando").type(Typo.caption).foregroundStyle(Palette.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, Size.space2)
                            .accessibilityAddTraits(.isHeader)
                    }
                    sessionRows(order.working)
                }
                .padding(.horizontal, 7)
                .padding(.bottom, Size.space3)
                .frame(minHeight: viewport.size.height)
            }
            .accessibilityLabel("Sessões de agentes")
        }
    }

    private func sessionRows(_ sessions: [AgentSession]) -> some View {
        let colors = model.sessions.projectColors
        return LazyVStack(spacing: Size.space1) {
            ForEach(sessions) { session in
                SessionRow(
                    session: session,
                    projection: model.sessions.projection(session.id),
                    projectColor: session.projectID.flatMap { colors[$0] },
                    agentName: model.agentShortName(session.selection.providerID),
                    isSelected: model.connectors.destination == .agents && model.sessions.selectedSessionID == session.id,
                    connection: model.sessionConnection(for: session),
                    onSelect: {
                        model.sessions.selectedSessionID = session.id
                        model.connectors.navigate(to: .agents)
                        model.scheduleSave()
                    },
                    onDelete: { model.sessionToDelete = session }
                )
                .contextMenu {
                    Button("Abrir ao lado") { model.openBeside(session.id) }
                        .disabled(model.sessions.selectedSessionID == session.id)
                    Button("Abrir em nova janela") { openWindow(id: "session", value: session.id) }
                    Divider()
                    Button("Reiniciar sessão do agente") {
                        if model.sessions.restartAgentSession(session.id) {
                            model.showToast("O próximo turno reabre a sessão do agente com skills e MCP atualizados.")
                        }
                    }
                    .disabled(!model.sessions.canRestartAgentSession(session.id))
                    Divider()
                    SessionOrganizationMenu(session: session)
                    Divider()
                    Button("Excluir sessão", role: .destructive) { model.sessionToDelete = session }
                }
                ForEach(session.subagents) { sub in
                    SubagentRow(subagent: sub) { subagentToShow = SubagentRef(session: session.id, subagent: sub.id) }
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
    let agentName: String
    let isSelected: Bool
    var connection: SessionBadgeConnection?
    let onSelect: () -> Void
    let onDelete: () -> Void
    @State private var hovering = false
    @FocusState private var trashFocused: Bool

    private var status: SessionCardStatus? { projection?.cardStatus(now: Date(), connection: connection) }
    private var statusDescription: String { status?.label ?? session.status.label }

    var body: some View {
        let status = status
        let reference = SessionReferenceLine(projection?.references ?? [])
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: Size.space1) {
                HStack(spacing: Size.space2) {
                    if let projectColor { ProjectColorDot(color: projectColor) }
                    Text(session.project).type(Typo.metadata).foregroundStyle(Palette.textSecondary).lineLimit(1)
                    Spacer(minLength: 0)
                    if let status { SessionCardStatusView(status: status).opacity(showsTrash ? 0 : 1) }
                }
                Text(session.title).type(Typo.bodyEmphasis).foregroundStyle(Palette.text).lineLimit(1)
                HStack(spacing: Size.space2) {
                    referenceLabel(reference)
                    Spacer(minLength: 0)
                    agentIcon
                }
            }
            .padding(.vertical, 9)
            .padding(.horizontal, Size.space3)
            .frame(maxWidth: .infinity, minHeight: Size.sessionRowHeight, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(isSelected ? Palette.selection : hovering ? Palette.hover : .clear))
            .contentShape(Rectangle())
        }
        .clickableCursor()
        .buttonStyle(.plain)
        .focusRing(radius: 10)
        .help(session.title)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(session.title), \(agentName), \(session.project), \(statusDescription), \(reference.spoken)")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .overlay(alignment: .topTrailing) {
            // A lixeira só aparece com o cursor sobre o card (ou com foco do teclado) e cobre o canto do status.
            IconButton(symbol: "trash", label: "Excluir sessão \(session.title)", size: 24, tint: Palette.error, action: onDelete)
                .focused($trashFocused)
                // Opacidade 0 tiraria o botão da árvore de acessibilidade; 0,01 o mantém para teclado e VoiceOver.
                .opacity(showsTrash ? 1 : 0.01)
                .padding(.top, Size.space1)
                .padding(.trailing, Size.space1)
        }
        .onHover { hovering = $0 }
    }

    private var showsTrash: Bool { hovering || trashFocused }

    private func referenceLabel(_ reference: SessionReferenceLine) -> some View {
        HStack(spacing: Size.space1) {
            if let asset = reference.iconAsset {
                Image(asset).renderingMode(.template).resizable().scaledToFit().frame(width: 12, height: 12)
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

struct SubagentRow: View {
    let subagent: SubagentInfo
    var onOpen: () -> Void = {}
    var body: some View {
        Button(action: onOpen) { content }
            .clickableCursor()
            .buttonStyle(.plain)
            .help("Abrir \(subagent.title) só para leitura")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Subagente: \(subagent.title), \(subagent.status.label)")
            .accessibilityHint("Abre a atividade do subagente só para leitura")
            .accessibilityAddTraits(.isButton)
    }

    private var content: some View {
        HStack(spacing: Size.space2) {
            Image(systemName: "arrow.turn.down.right").font(.system(size: 10)).foregroundStyle(Palette.textSecondary)
            StatusGlyph(symbol: subagent.status.symbol, tone: subagent.status.tone)
            Text(subagent.title).type(Typo.metadata).foregroundStyle(Palette.textSecondary).lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.leading, 28)
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }
}
