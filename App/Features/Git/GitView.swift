import SwiftUI
import AppKit
import Domain

/// Tela do Git: barra lateral, área de trabalho e barra de status.
struct GitView: View {
    @Environment(AppModel.self) private var model
    /// Quanto a barra cresceu no arraste em andamento.
    @GestureState private var dragGrowth: CGFloat = 0

    private var git: GitController { model.git }

    var body: some View {
        let screen = git.screen
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if !screen.isSidebarHidden {
                    GitSidebar(openRepository: openRepository, initialize: initializeRepository)
                        .frame(width: GitScreenModel.clamped(screen.sidebarWidth + dragGrowth))
                    divider
                }
                GitWorkspace(openRepository: openRepository)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if let root = git.repository { GitStatusBar(root: root) }
        }
        .background(Palette.canvas)
        .modifier(GitDialogs())
        .task { await git.showDiff() }
        .onDisappear { git.hideDiff() }
    }

    private var divider: some View {
        let screen = git.screen
        return Rectangle()
            .fill(Palette.separator)
            .frame(width: 1)
            .overlay(Color.clear.frame(width: 7).contentShape(Rectangle())
                .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .updating($dragGrowth) { value, growth, _ in growth = value.translation.width }
                    .onEnded { screen.sidebarWidth += $0.translation.width }))
            .zIndex(1)
            .accessibilityElement()
            .accessibilityLabel(UIText(.gitSidebarWidth))
            .accessibilityValue(UIText(.commonPoints(count: Int(screen.sidebarWidth))))
            .accessibilityAdjustableAction { screen.sidebarWidth += $0 == .increment ? 12 : -12 }
    }

    private func openRepository() {
        if let path = chooseDirectory() { Task { await git.open(path) } }
    }

    private func initializeRepository() {
        if let path = chooseDirectory() { Task { await git.initialize(path) } }
    }

    private func chooseDirectory() -> String? {
        guard !model.composition.uiTesting else { return nil }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        return panel.runModal() == .OK ? panel.url?.path : nil
    }
}

/// Folhas e confirmações da tela.
private struct GitDialogs: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        let git = model.git
        @Bindable var screen = git.screen
        content
            .confirmationDialog(screen.confirmation?.title ?? .verbatim(""), isPresented: Binding(
                get: { screen.confirmation != nil }, set: { if !$0 { screen.confirmation = nil } }
            ), presenting: screen.confirmation) { request in
                Button(request.actionLabel, role: request.isDestructive ? .destructive : nil) {
                    Task { await git.perform(request) }
                }
                Button(UIText(.commonCancel), role: .cancel) {}
            } message: { request in
                Text(request.message)
            }
            .interfaceSheet(item: $screen.sheet) { sheet in
                if case .clone = sheet { GitCloneView() }
                else if let root = git.repository { self.sheet(sheet, root: root) }
            }
    }

    @ViewBuilder private func sheet(_ sheet: GitSheet, root: String) -> some View {
        switch sheet {
        case .branches: GitBranchPicker(root: root)
        case .newStash: GitNewStashView(root: root)
        case .stashes: GitStashesView(root: root)
        case .worktrees: GitWorktreesView(root: root)
        case .remotes:
            GitRemotesView(root: root, branch: model.git.statuses[root].flatMap { $0.branch == "(detached)" ? nil : $0.branch })
        case .compare(let reference): GitCompareView(root: root, reference: reference)
        case .merge(let source): GitMergeSheet(root: root, source: source)
        case .shortcuts: GitShortcutsView()
        case .fileHistory(let path): GitFileHistoryView(root: root, path: path)
        case .clone: EmptyView()
        }
    }
}

private struct GitCloneView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var remote = ""

    private var url: String { remote.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space4) {
            SectionTitle(text: UIText(.gitCloneRepository))
            LabeledField(label: UIText(.gitAddress), placeholder: UIText(.gitAddressPlaceholder), text: $remote)
            HStack {
                Spacer()
                Button(UIText(.commonCancel), role: .cancel) { dismiss() }
                    .buttonStyle(WSButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button(UIText(.gitChooseDestinationFolder)) { chooseDestination() }
                    .buttonStyle(WSButtonStyle(variant: .primary))
                    .disabled(url.isEmpty)
            }
        }
        .padding(Size.space5)
        .frame(width: 440)
        .background(Palette.surface)
    }

    private func chooseDestination() {
        guard !model.composition.uiTesting else { return }
        let panel = NSSavePanel()
        panel.title = model.text(UIText(.gitCloneDestination))
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let path = panel.url?.path else { return }
        let url = url
        dismiss()
        Task { await model.git.clone(url, into: path) }
    }
}
