import SwiftUI
import Domain

/// Área à direita da barra: avisos, operação em andamento e o arquivo selecionado.
struct GitWorkspace: View {
    @Environment(AppModel.self) private var model
    let openRepository: () -> Void

    private var git: GitController { model.git }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            toolbar
            Divider().overlay(Palette.separator)
            if let root = git.repository, let operation = git.activeOperation {
                operationBanner(operation, root: root)
                Divider().overlay(Palette.separator)
            }
            if let error = git.error {
                InlineNotice(tone: .error, title: UIText(error)) {
                    IconButton(symbol: "xmark", label: UIText(.gitDismissNotice), size: 20) { git.dismissError() }
                }
                .textSelection(.enabled)
                .padding(Size.space3)
            }
            if let root = git.repository, let item = git.openTabs.selected {
                if case .change(let change) = item, change.group == .conflict { GitMergeView(root: root, change: change) }
                else if case .revision(let revision) = item, revision.file == nil { GitCommitPage(root: root, revision: revision) }
                else { GitEditor(root: root, item: item) }
            } else {
                empty.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            // O editor de diff tem as próprias letras; nas outras áreas só o "?" age.
            if !showsEditor {
                GitKeyCatcher(request: git.screen.focusRequest, yieldsToText: git.openTabs.selected == nil) { letter in
                    guard letter == "?" else { return false }
                    git.screen.sheet = .shortcuts
                    return true
                }
                .accessibilityHidden(true)
            }
        }
        .background(Palette.canvas)
    }

    private var showsEditor: Bool {
        switch git.openTabs.selected {
        case .change(let change): change.group != .conflict
        case .revision(let revision): revision.file != nil
        case nil: false
        }
    }

    private var toolbar: some View {
        let screen = git.screen
        return HStack(spacing: 0) {
            IconButton(symbol: "sidebar.left", label: screen.isSidebarHidden ? UIText(.gitShowSidebar) : UIText(.gitCollapseSidebar),
                       size: Size.scmRowHeight, iconSize: 14) { screen.isSidebarHidden.toggle() }
                .keyboardShortcut("b", modifiers: .command)
                .padding(.horizontal, Size.space2)
            if let root = git.repository { GitTabBar(root: root) }
            Spacer(minLength: 0)
            if git.isLoading { ProgressView().controlSize(.small).padding(.trailing, Size.space2).accessibilityLabel(UIText(.gitLoading)) }
        }
        .frame(height: 40)
        .background(Palette.sidebar)
    }

    private func operationBanner(_ operation: GitOperation, root: String) -> some View {
        let hasConflicts = git.statuses[root]?.changes.contains { $0.group == .conflict } == true
        return HStack(spacing: Size.space2) {
            Label(UIText(.gitOperationInProgress(capitalized: operation.rawValue.capitalized)), systemImage: "exclamationmark.triangle")
                .type(Typo.label).foregroundStyle(Palette.warning)
            Spacer()
            Button(UIText(.gitContinue)) { Task { await git.finish(operation, abort: false, at: root) } }
                .clickableCursor()
                .buttonStyle(GitSmallButtonStyle())
                .disabled(git.busy.contains(root) || hasConflicts)
                .help(hasConflicts ? UIText(.gitResolveBeforeContinuing) : UIText(.gitFinishesOperation))
            Button(UIText(.gitAbortMenu)) { git.screen.confirmation = GitConfirmation(root: root, kind: .abort(operation)) }
                .clickableCursor()
                .buttonStyle(GitSmallButtonStyle(color: Palette.error))
                .disabled(git.busy.contains(root))
        }
        .padding(.horizontal, Size.space3)
        .padding(.vertical, Size.space2)
        .background(Palette.warningSurface)
    }

    @ViewBuilder private var empty: some View {
        if let root = git.repository, let status = git.statuses[root] {
            let first = GitChangeGroup.allCases.lazy.flatMap { group in status.changes.filter { $0.group == group } }.first
            GitEmptyWorkspace(symbol: first == nil ? "checkmark" : "doc.text",
                              title: first == nil ? UIText(.gitCleanTree) : UIText(.gitSelectFileOrCommit),
                              detail: first == nil ? UIText(.gitNoChangesIn(lastPathComponent: URL(fileURLWithPath: root).lastPathComponent, branch: status.branch))
                                  : UIText(.gitSelectHint)) {
                if let first {
                    Button(UIText(.gitOpenFirstChange)) { Task { await git.select(first, at: root) } }.buttonStyle(WSButtonStyle(variant: .primary))
                }
                if first == nil, let offer = git.mergeOffer(at: root) {
                    Button(offer.actionLabel, systemImage: "arrow.triangle.merge") { git.screen.sheet = .merge(source: offer.source) }
                        .buttonStyle(WSButtonStyle(variant: .primary))
                }
                Button(UIText(.gitSwitchBranch), systemImage: "arrow.triangle.branch") { git.screen.sheet = .branches }.buttonStyle(WSButtonStyle())
            }
        } else if git.repository == nil, !git.isLoading {
            GitEmptyWorkspace(symbol: "folder", title: UIText(.gitNoRepositoryOpen), detail: UIText(.gitNoRepositoryOpenHint)) {
                Button(UIText(.gitOpenRepository), systemImage: "folder", action: { openRepository() }).buttonStyle(WSButtonStyle())
            }
        } else {
            Color.clear
        }
    }
}

private struct GitEmptyWorkspace<Actions: View>: View {
    let symbol: String
    let title: UIText
    let detail: UIText
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: Size.space3) {
            Image(systemName: symbol).font(.system(size: 22)).foregroundStyle(Palette.textSecondary)
                .frame(width: 52, height: 52)
                .surface(radius: Size.radiusCard)
                .accessibilityHidden(true)
            Text(title).type(Typo.sectionTitle).foregroundStyle(Palette.text).accessibilityAddTraits(.isHeader)
            Text(detail).type(Typo.body).foregroundStyle(Palette.textSecondary).multilineTextAlignment(.center)
            HStack(spacing: Size.space2) { actions }
        }
        .frame(maxWidth: 420)
        .padding(Size.space5)
    }
}

/// Botão compacto das barras do Git.
struct GitSmallButtonStyle: ButtonStyle {
    var color = Palette.text
    var height: CGFloat = 26
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .type(Typo.metadata)
            .foregroundStyle(color)
            .fixedSize()
            .padding(.horizontal, 10)
            .frame(height: height)
            .background(RoundedRectangle(cornerRadius: Size.radiusControl).fill(configuration.isPressed ? Palette.hover : Palette.surface))
            .overlay(RoundedRectangle(cornerRadius: Size.radiusControl).strokeBorder(Palette.componentBorder))
            .opacity(isEnabled ? 1 : 0.48)
            .contentShape(Rectangle())
            .focusRing()
    }
}
