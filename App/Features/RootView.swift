import SwiftUI
import Domain
import Application

/// Trilho (52 pt) · painel de sessões (200–300 pt, recolhível) · workspace flexível.
struct RootView: View {
    @Environment(AppModel.self) private var model
    /// Quanto o painel de sessões cresceu no arraste em andamento. A largura só vai para as preferências ao soltar.
    @GestureState private var dragGrowth: Double?
    @State private var entrances = EntranceMemory()

    var body: some View {
        let _ = BodyCounter.hit("RootView")
        let _ = PanelEntrance.trackSidebar(isOpen: !model.preferences.sidebarCollapsed, in: entrances)
        GeometryReader { proxy in
            VStack(spacing: 0) {
            // Faixa da barra de título: dá um fundo próprio aos controles da janela.
            Rectangle()
                .fill(Palette.rail)
                .frame(height: 28)
                .overlay(alignment: .bottom) { Rectangle().fill(Palette.separator).frame(height: 1) }
                .accessibilityHidden(true)
                .overlay(alignment: .leading) {
                    // Deixa de fora os botões de janela (semáforo), à esquerda.
                    TitlebarDoubleClickArea().padding(.leading, 80)
                }
            HStack(spacing: 0) {
                RailView()
                if showsSidebar {
                    Group { if isGitHub { GitHubSidebar() } else { SessionsSidebar() } }
                        .frame(width: sidebarWidth(for: proxy.size.width))
                    divider(windowWidth: proxy.size.width)
                }
                WorkspaceView(windowWidth: proxy.size.width)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            }
            .overlay(alignment: .bottomTrailing) { ToastHost() }
        }
        .frame(minWidth: Size.windowMinWidth, minHeight: Size.windowMinHeight)
        .background(Palette.canvas)
        .foregroundStyle(Palette.text)
        .ignoresSafeArea()
        .modifier(WorkspaceSheetHost())
        .modifier(ImagePreviewHost())
        .modifier(RefinementPublishingHost())
        .interfaceSheet(isPresented: Binding(get: { model.operations.awaitingConfirmation != nil },
                                    set: { if !$0 { model.operations.dismiss() } })) {
            if let request = model.operations.awaitingConfirmation { ConfirmationSheet(request: request) }
        }
        .alert(UIText(.settingsContinueWithTheAvailableAgents),
               isPresented: Binding(get: { model.pendingParallel != nil }, set: { if !$0 { model.pendingParallel = nil } }),
               presenting: model.pendingParallel) { request in
            Button(UIText(.settingsContinue)) { model.confirmParallel(request) }
            Button(UIText(.commonCancel), role: .cancel) {}
        } message: { request in
            Text(request.message)
        }
        .alert(UIText(.settingsLocalDataRecovered), isPresented: Binding(get: { model.recoveryWarning != nil },
                                                               set: { if !$0 { model.recoveryWarning = nil } })) {
            Button(UIText(.settingsOk)) { model.recoveryWarning = nil }
        } message: {
            Text(model.recoveryWarning ?? .verbatim(""))
        }
        .modifier(GitFolderSync())
        .task(id: model.git.roots) {
            guard !model.git.roots.isEmpty else { return }
            await model.git.refreshPeriodically { NSApplication.shared.occlusionState.contains(.visible) }
        }
        .environment(\.fontPreferences, model.preferences.font)
        .environment(\.entranceMemory, entrances)
        .interfaceLanguage()
    }

    /// A área do GitHub tem painel próprio, no mesmo lugar e com a mesma largura.
    private var isGitHub: Bool { model.isGitHubDestination }

    /// Git e Configurações têm painel próprio dentro da tela. O Dashboard ocupa a largura toda.
    private var showsSidebar: Bool { !model.preferences.sidebarCollapsed && ![.dashboard, .git, .settings].contains(model.connectors.destination) }

    private func sidebarWidth(for window: CGFloat) -> CGFloat {
        // Comprime o painel para garantir o workspace mínimo.
        let maxForWorkspace = window - Size.railWidth - Size.workspaceMinWidth - 1
        let preferred = CGFloat(preferredWidth(growing: dragGrowth ?? 0))
        return min(max(Size.sessionSidebarMinWidth, min(preferred, maxForWorkspace)), Size.sessionSidebarMaxWidth)
    }

    private func preferredWidth(growing growth: Double) -> Double {
        min(max(model.preferences.sidebarWidth + growth, Size.sessionSidebarMinWidth), Size.sessionSidebarMaxWidth)
    }

    private func divider(windowWidth: CGFloat) -> some View {
        Rectangle()
            .fill(Palette.separator)
            .frame(width: 1)
            .overlay(Color.clear.frame(width: 7).contentShape(Rectangle()).onHover { inside in
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .gesture(DragGesture(minimumDistance: 1).updating($dragGrowth) { value, growth, _ in
                growth = value.translation.width
            }.onEnded { value in
                model.preferences.sidebarWidth = preferredWidth(growing: value.translation.width)
                model.scheduleSave()
            }))
            .accessibilityElement()
            .accessibilityLabel(isGitHub ? UIText(.settingsGitHubPanelWidth) : UIText(.settingsSessionsPanelWidth))
            .accessibilityValue(UIText(.commonPoints(count: Int(model.preferences.sidebarWidth))))
            .accessibilityAdjustableAction { direction in
                model.updatePreferences { prefs in
                    let delta: Double = direction == .increment ? 12 : -12
                    prefs.sidebarWidth = min(max(prefs.sidebarWidth + delta, Size.sessionSidebarMinWidth), Size.sessionSidebarMaxWidth)
                }
            }
    }
}

/// Aviso no canto da janela. Fica fora do corpo da raiz: só esta parte lê o aviso, e mostrá-lo não refaz as telas.
private struct ToastHost: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let toast = model.toastMessage {
                ToastView(message: toast, tone: model.toastTone).padding(14)
                    // A tela do Git tem uma barra de status no rodapé.
                    .padding(.bottom, model.connectors.destination == .git ? Size.scmStatusBarHeight : 0)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: Tokens.Motion.entrance), value: model.toast == nil)
    }
}

/// Leva a pasta da sessão aberta para o Git. Fica fora do corpo da raiz: só esta parte lê a sessão.
private struct GitFolderSync: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        let folder = model.sessions.selectedInfo?.workingDirectory
        content.task(id: folder) { await model.git.setWorkspace(folder) }
    }
}

struct WorkspaceView: View {
    @Environment(AppModel.self) private var model
    let windowWidth: CGFloat
    @State private var entrances = EntranceMemory()

    var padding: CGFloat {
        if windowWidth >= Size.layoutWideFrom { return Size.workspacePaddingWide }
        if windowWidth >= Size.layoutCompactBelow { return Size.workspacePadding }
        return Size.workspacePaddingCompact
    }

    var body: some View {
        let _ = BodyCounter.hit("WorkspaceView")
        Group {
            switch model.connectors.destination {
            case .agents:
                let selected = model.sessions.selectedSessionID
                let _ = selected.map { PanelEntrance.trackSide($0, isOpen: model.panels.state(for: $0).isVisible, in: entrances) }
                HStack(spacing: 0) {
                    ConversationView(padding: padding, compact: windowWidth < Size.layoutCompactBelow)
                        .frame(minWidth: Size.workspaceMinWidth)
                    if let id = selected, model.panels.state(for: id).isVisible,
                       let session = model.sessions.info(id) {
                        SidePanelView(session: session).environment(\.entranceMemory, entrances)
                    }
                }
            case .dashboard:
                DashboardView(padding: padding, isCompact: windowWidth < Size.layoutCompactBelow)
            case .git:
                GitView()
            case .inbox:
                InboxView(padding: padding)
            case .settings:
                SettingsView(padding: padding)
            case .usage:
                UsageView(padding: padding)
            case .contributed(let connector, let contribution):
                ContributedDestinationView(connector: connector, contribution: contribution, padding: padding)
            }
        }
        .environment(\.workspacePadding, padding)
    }
}

private struct WorkspacePaddingKey: EnvironmentKey { static let defaultValue: CGFloat = Size.workspacePadding }
extension EnvironmentValues {
    var workspacePadding: CGFloat {
        get { self[WorkspacePaddingKey.self] }
        set { self[WorkspacePaddingKey.self] = newValue }
    }
}
