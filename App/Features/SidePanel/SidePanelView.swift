import SwiftUI
import AppKit
import Domain
import Application

// MARK: Ações

extension AppModel {
    /// Botão e atalho do painel: sem abas, abre Diff (ou Arquivos fora de repositório); com abas, recolhe ou mostra.
    func toggleSidePanel() {
        guard let id = sessions.selectedSessionID else { return }
        let state = panels.state(for: id)
        if state.tabs.isEmpty {
            panels.open(sessions.session(id)?.workingDirectory == nil ? .terminal : .diff, in: id)
        } else if state.selected != nil {
            panels.toggleCollapsed(in: id)
        }
    }

    /// Abre outra sessão como chat lateral da sessão selecionada.
    func openBeside(_ other: SessionID) {
        guard let current = sessions.selectedSessionID else { return }
        if current == other {
            showToast("Essa já é a sessão aberta.")
            return
        }
        panels.openSession(other, beside: current)
    }

    func attachToComposer(note title: String, scope: String, comment: String?, url: String?, to id: SessionID) {
        sessions.addContext(id, ContextItem(kind: .note, source: nil, title: title, externalID: url, scope: scope,
                                            comment: comment?.isEmpty == true ? nil : comment))
        focusComposerToken += 1
    }
}

// MARK: Painel

/// Painel direito da sessão: abas, botão +, redimensionar e recolher.
struct SidePanelView: View {
    @Environment(AppModel.self) private var model
    let session: AgentSession
    /// Quanto o painel cresceu no arraste em andamento. A largura só vai para as preferências ao soltar.
    @GestureState private var dragGrowth: Double?
    @State private var choosingWindow = false

    private var state: SidePanelState { model.panels.state(for: session.id) }
    private var width: Double { SidePanelState.clamped(state.width + (dragGrowth ?? 0)) }

    var body: some View {
        let _ = BodyCounter.hit("SidePanelView")
        HStack(spacing: 0) {
            resizeHandle
            VStack(spacing: 0) {
                tabBar
                Rectangle().fill(Palette.separator).frame(height: 1)
                if let tab = state.selected {
                    content(tab)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .id(tab.id)
                }
            }
            // Só o conteúdo, ao abrir o painel. A largura muda na hora: animá-la refaria o layout da conversa a cada quadro.
            .entrance(key: PanelEntrance.side(session.id), lift: 0)
            .background(Palette.sidebar)
        }
        .frame(width: width)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Painel lateral")
        .accessibilityIdentifier("side-panel")
        .sheet(isPresented: $choosingWindow) { WindowPickerSheet(sessionID: session.id) }
    }

    private var tabBar: some View {
        HStack(spacing: 2) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(state.tabs) { tab in tabButton(tab) }
                }
            }
            Menu {
                ForEach(model.panelTools(for: session.id)) { tab in
                    Button(tab.title, systemImage: tab.symbol) { model.panels.open(tab, in: session.id) }
                }
                Divider()
                Button("Capturar janela do Mac…", systemImage: "macwindow") { choosingWindow = true }
            } label: {
                Image(systemName: "plus").font(.system(size: 12, weight: .semibold))
                    .frame(width: 28, height: 28)
            }
            .clickableCursor()
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .help("Adicionar ferramenta ao painel")
            .accessibilityLabel("Adicionar ao painel")
            .accessibilityIdentifier("side-panel-add")
            IconButton(symbol: "sidebar.right", label: "Recolher painel lateral", size: 28) { model.panels.toggleCollapsed(in: session.id) }
        }
        .padding(.horizontal, Size.space2)
        .frame(height: 36)
    }

    private func tabButton(_ tab: SidePanelTab) -> some View {
        let selected = state.selected == tab
        let title = tabTitle(tab)
        return HStack(spacing: 4) {
            Button { model.panels.select(tab, in: session.id) } label: {
                Label(title, systemImage: tab.symbol).labelStyle(.titleAndIcon).type(Typo.caption).lineLimit(1)
            }
            .clickableCursor()
            .buttonStyle(.plain)
            .accessibilityLabel("Aba \(title)")
            .accessibilityAddTraits(selected ? .isSelected : [])
            Button { model.panels.close(tab, in: session.id) } label: {
                Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
            }
            .clickableCursor()
            .buttonStyle(.plain)
            .accessibilityLabel("Fechar aba \(title)")
        }
        .padding(.horizontal, Size.space2).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 6).fill(selected ? Palette.selection : Color.clear))
        .foregroundStyle(selected ? Palette.text : Palette.textSecondary)
    }

    private func tabTitle(_ tab: SidePanelTab) -> String {
        if case .session(let id) = tab, let other = model.sessions.info(id) { return other.title }
        return tab.title
    }

    @ViewBuilder
    private func content(_ tab: SidePanelTab) -> some View {
        switch tab {
        case .diff:
            if session.workingDirectory != nil {
                ChangesView(sessionID: session.id, scope: .session, embedded: true)
            } else {
                NoFolderNotice()
            }
        case .files:
            if let folder = session.workingDirectory { FileBrowserView(sessionID: session.id, root: folder) } else { NoFolderNotice() }
        case .terminal: TerminalPanelView(session: session)
        case .browser: BrowserPanelView(sessionID: session.id)
        case .pullRequest: PullRequestPanelView(session: session)
        case .linkedItems: LinkedItemsPanelView(session: session)
        case .device: DevicePanelView(sessionID: session.id)
        case .refinement: if let projection = model.sessions.projection(session.id) { RefinementPanel(projection: projection) }
        case .session(let other): SessionSideView(sessionID: other, compact: true)
        }
    }

    private var resizeHandle: some View {
        Rectangle().fill(Palette.separator).frame(width: 1)
            .overlay(Color.clear.frame(width: 7).contentShape(Rectangle()).onHover { inside in
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .gesture(DragGesture(minimumDistance: 1).updating($dragGrowth) { value, growth, _ in
                growth = -value.translation.width
            }.onEnded { value in
                model.panels.setWidth(state.width - value.translation.width, in: session.id)
            }))
            .accessibilityElement()
            .accessibilityLabel("Largura do painel lateral")
            .accessibilityValue("\(Int(width)) pontos")
            .accessibilityAdjustableAction { direction in
                model.panels.setWidth(state.width + (direction == .increment ? 24 : -24), in: session.id)
            }
    }
}

struct NoFolderNotice: View {
    var body: some View {
        EmptyState(message: "A sessão não tem pasta de projeto.", detail: "Escolha a pasta em Opções da sessão.")
            .padding(Size.space4)
    }
}

// MARK: PR e itens vinculados

struct PullRequestPanelView: View {
    @Environment(AppModel.self) private var model
    let session: AgentSession

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space3) {
            if let linked = session.linkedPullRequest {
                let pr = linked.pullRequest
                Text("#\(pr.number) \(pr.title)").type(Typo.bodyEmphasis).textSelection(.enabled)
                LinkedPullRequestPill(session: session)
                Text("Atualizado \(linked.updatedAt.formatted(date: .omitted, time: .shortened)) · \(model.displayName(linked.connector))")
                    .type(Typo.caption).foregroundStyle(Palette.textSecondary)
                HStack {
                    Button("Atualizar") { Task { await model.workspace.refreshLinkedPullRequest(session.id) } }.clickableCursor()
                    if let url = pr.url { Button("Abrir no navegador") { NSWorkspace.shared.open(url) }.clickableCursor() }
                }
                .buttonStyle(WSButtonStyle(variant: .secondary))
            } else {
                EmptyState(message: "Nenhum pull request ligado à sessão.",
                           detail: "Abra um PR a partir das mudanças da sessão; ele aparece aqui com estado e checks.")
                if session.workingDirectory != nil {
                    Button("Abrir pull request…") { model.workspaceSheet = .pullRequest(session.id) }
                        .buttonStyle(WSButtonStyle(variant: .primary))
                }
            }
            Spacer()
        }
        .padding(Size.space4)
    }
}

struct LinkedItemsPanelView: View {
    @Environment(AppModel.self) private var model
    let session: AgentSession

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Size.space2) {
                if session.context.isEmpty {
                    EmptyState(message: "Nenhum item vinculado.",
                               detail: "Work items, issues, PRs, arquivos e anotações adicionados ao contexto aparecem aqui.")
                }
                ForEach(session.context) { item in
                    HStack(alignment: .top, spacing: Size.space2) {
                        Image(systemName: symbol(item.kind)).foregroundStyle(Palette.textSecondary).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).type(Typo.body).lineLimit(2)
                            if let scope = item.scope, item.kind != .note { Text(scope).type(Typo.caption).foregroundStyle(Palette.textSecondary).lineLimit(1) }
                            if let comment = item.comment { Text(comment).type(Typo.caption).foregroundStyle(Palette.textSecondary).lineLimit(3) }
                        }
                        Spacer()
                        IconButton(symbol: "xmark", label: "Remover \(item.title) do contexto", size: 24) {
                            model.sessions.removeContext(session.id, item.id)
                        }
                    }
                    .padding(Size.space2)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Palette.surface))
                }
            }
            .padding(Size.space4)
        }
    }

    private func symbol(_ kind: ContextItem.Kind) -> String {
        switch kind {
        case .workItem: "checklist"
        case .issue: "exclamationmark.circle"
        case .repository: "shippingbox"
        case .pullRequest: "arrow.triangle.pull"
        case .pipeline: "gearshape.2"
        case .thread: "bubble.left"
        case .file: "doc"
        case .note: "note.text"
        case .quote: "text.quote"
        }
    }
}

// MARK: Sessão ao lado e em nova janela

/// Outra sessão ao lado (ou numa janela própria): conversa, aprovações e um campo de envio rápido.
struct SessionSideView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    let sessionID: SessionID
    var compact = false
    @State private var text = ""

    var body: some View {
        if let projection = model.sessions.projection(sessionID) {
            let session = projection.info
            VStack(alignment: .leading, spacing: Size.space2) {
                HStack {
                    StatusGlyph(symbol: session.status.symbol, tone: session.status.tone)
                    Text(session.title).type(Typo.bodyEmphasis).lineLimit(1)
                    Spacer()
                    if compact {
                        IconButton(symbol: "macwindow.badge.plus", label: "Abrir em nova janela", size: 26) { openWindow(id: "session", value: sessionID) }
                    }
                    IconButton(symbol: "arrow.up.left.square", label: "Ir para a sessão", size: 26) {
                        model.sessions.selectedSessionID = sessionID
                        model.connectors.navigate(to: .agents)
                    }
                }
                ThreadView(projection: projection).frame(maxWidth: .infinity, maxHeight: .infinity)
                HStack {
                    TextField("Mensagem para \(session.title)", text: $text)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(send)
                        .accessibilityIdentifier("side-session-input")
                    Button("Enviar", action: send).clickableCursor().disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .padding(compact ? Size.space3 : Size.space6)
        } else {
            EmptyState(message: "A sessão não existe mais.").padding(Size.space4)
        }
    }

    private func send() {
        let message = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else { return }
        model.sessions.updateDraft(sessionID, message)
        if model.sessions.submit(sessionID) { text = "" } else { model.showToast("A sessão não pode receber mensagens agora.") }
    }
}

/// Janela própria de uma sessão (`WindowGroup` por `SessionID`).
struct SessionWindowView: View {
    @Environment(AppModel.self) private var model
    let sessionID: SessionID

    var body: some View {
        SessionSideView(sessionID: sessionID)
            .frame(minWidth: 480, minHeight: 420)
            .background(Palette.canvas)
            .foregroundStyle(Palette.text)
            .environment(\.fontPreferences, model.preferences.font)
            .navigationTitle(model.sessions.info(sessionID)?.title ?? "Sessão")
            .modifier(WindowActivityScope())
    }
}
