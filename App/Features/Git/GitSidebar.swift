import SwiftUI
import Domain

/// Barra lateral do Git: repositório, commit, filtros e seções.
struct GitSidebar: View {
    @Environment(AppModel.self) private var model
    let openRepository: () -> Void
    let initialize: () -> Void

    private var git: GitController { model.git }

    var body: some View {
        let _ = BodyCounter.hit("GitSidebar")
        VStack(spacing: 0) {
            header
            Divider().overlay(Palette.separator)
            repositoryBar
            if let root = git.repository {
                GitCommitBox(root: root)
                GitMergeCard(root: root)
                Divider().overlay(Palette.separator)
                if let status = git.statuses[root] { GitFilterBar(status: status) }
                GitSections(root: root)
            } else {
                Spacer()
            }
        }
        .background(Palette.sidebar)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(UIText(.gitSourceControl))
    }

    private var header: some View {
        let screen = git.screen
        return HStack(spacing: Size.space1) {
            Text(UIText(.gitSourceControl)).type(Typo.label).foregroundStyle(Palette.textSecondary).lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: Size.space2)
            if let root = git.repository {
                IconButton(symbol: screen.showsTree ? "list.bullet" : "list.bullet.indent",
                           label: screen.showsTree ? UIText(.gitShowAsList) : UIText(.gitShowAsTree), size: Size.scmRowHeight, iconSize: 14) {
                    screen.showsTree.toggle()
                }
                IconButton(symbol: "arrow.clockwise", label: UIText(.gitRefresh), size: Size.scmRowHeight, iconSize: 14) {
                    Task { await git.fetch(root) }
                }
                .disabled(git.isLoading || git.busy.contains(root))
                GitActionsMenu(root: root)
            }
        }
        .padding(.leading, Size.space3)
        .padding(.trailing, Size.space2)
        .frame(height: 40)
    }

    private var repositoryBar: some View {
        HStack(spacing: Size.space2) {
            repositoryMenu
            if let root = git.repository, let status = git.statuses[root] { syncButton(root, status) }
        }
        .padding(.horizontal, Size.space3)
        .padding(.vertical, Size.space2)
    }

    private var repositoryMenu: some View {
        Menu {
            if git.roots.count > 0 {
                Section(UIText(.commonRepositories)) {
                    ForEach(git.roots, id: \.self) { root in
                        Button { Task { await git.focus(root) } } label: {
                            if root == git.repository { Label(title(root), systemImage: "checkmark") } else { Text(title(root)) }
                        }
                        .help(root)
                    }
                }
            }
            if !model.sessions.projects.isEmpty {
                Menu(UIText(.workProject)) {
                    ForEach(model.sessions.projects) { project in
                        Button { Task { await git.selectProject(project.workingDirectory) } } label: {
                            if git.projectDirectory == project.workingDirectory { Label(project.name, systemImage: "checkmark") }
                            else { Text(project.name) }
                        }
                        .help(project.workingDirectory)
                    }
                }
            }
            Divider()
            Button(UIText(.gitOpenRepositoryMenu), systemImage: "folder", action: { openRepository() })
            Button(UIText(.gitCloneRepositoryMenu), systemImage: "square.and.arrow.down") { git.screen.sheet = .clone }
            Button(UIText(.gitInitializeFolderMenu), systemImage: "plus.square", action: { initialize() })
        } label: {
            HStack(spacing: Size.space2) {
                Text(git.repository.map { .verbatim(title($0)) } ?? UIText(.commonRepositories)).type(Typo.label).foregroundStyle(Palette.text)
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.textSecondary)
            }
            .padding(.horizontal, 10)
            .frame(height: Size.scmControlHeight)
            .gitField()
            .contentShape(Rectangle())
        }
        .clickableCursor()
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .accessibilityLabel(UIText(.commonRepository))
        .accessibilityValue(git.repository.map(title) ?? "")
    }

    private func title(_ root: String) -> String {
        let name = URL(fileURLWithPath: root).lastPathComponent
        guard let count = git.statuses[root]?.changedPathCount, count > 0 else { return name }
        return "\(name) (\(count))"
    }

    @ViewBuilder private func syncButton(_ root: String, _ status: GitStatus) -> some View {
        let isDetached = status.branch == "(detached)"
        let publishes = status.upstream == nil
        Button { Task { await git.synchronize(root) } } label: {
            HStack(spacing: Size.space1) {
                if git.busy.contains(root) { ProgressView().controlSize(.mini) }
                else { Image(systemName: publishes ? "icloud.and.arrow.up" : "arrow.triangle.2.circlepath").font(.system(size: 11, weight: .semibold)) }
                Text(publishes ? UIText(.gitPublishBranch) : .verbatim("↓\(status.behind) ↑\(status.ahead)")).monospacedDigit()
            }
            .type(Typo.label)
            .foregroundStyle(Palette.accent)
            .fixedSize()
            .padding(.horizontal, 10)
            .frame(height: Size.scmControlHeight)
            .background(RoundedRectangle(cornerRadius: Size.radiusControl).fill(Palette.successSurface))
            .overlay(RoundedRectangle(cornerRadius: Size.radiusControl).strokeBorder(Palette.accent.opacity(0.4)))
        }
        .clickableCursor()
        .buttonStyle(PressFeedbackStyle())
        .focusRing()
        .disabled(git.busy.contains(root) || git.activeOperation != nil || isDetached)
        .opacity(isDetached ? 0.48 : 1)
        .help(publishes ? UIText(.gitPublishHelp(branch: status.branch))
              : UIText(.gitSyncHelp(upstream: status.upstream ?? "", behind: "\(status.behind)", ahead: "\(status.ahead)")))
        .accessibilityLabel(publishes ? UIText(.gitPublishBranch) : UIText(.gitSync))
        .accessibilityValue(publishes ? .verbatim("") : UIText(.gitToReceiveSend(behind: "\(status.behind)", ahead: "\(status.ahead)")))
    }
}

extension View {
    /// Moldura dos campos da barra do Git.
    func gitField(border: Color = Palette.componentBorder) -> some View {
        background(RoundedRectangle(cornerRadius: Size.radiusControl).fill(Palette.canvas))
            .overlay(RoundedRectangle(cornerRadius: Size.radiusControl).strokeBorder(border, lineWidth: Size.borderWidth))
    }
}

/// Menu "⋯" com as operações do repositório.
struct GitActionsMenu: View {
    @Environment(AppModel.self) private var model
    let root: String

    var body: some View {
        let git = model.git
        let screen = git.screen
        let status = git.statuses[root]
        let changes = status?.changes ?? []
        let pending = changes.filter { $0.group == .pending }
        let staged = changes.filter { $0.group == .staged }
        let isDetached = status?.branch == "(detached)"
        Menu {
            Button(UIText(.gitPull)) { Task { await git.updateRemote(.pull, at: root) } }.disabled(status?.upstream == nil)
            Button(status?.upstream == nil ? UIText(.gitPublishBranch) : UIText(.gitPush)) { Task { await git.push(root) } }.disabled(isDetached)
            Button(UIText(.gitFetch)) { Task { await git.fetch(root) } }
            Button(UIText(.gitRemotesMenu)) { screen.sheet = .remotes }
            Divider()
            if let source = status?.branch, !isDetached {
                Button(git.mergeOffer(at: root)?.actionLabel ?? UIText(.gitMergeElsewhereMenu)) { screen.sheet = .merge(source: source) }
                    .disabled(git.activeOperation != nil)
            }
            Button(UIText(.gitBranchesMenu)) { screen.sheet = .branches }
            Button(UIText(.gitWorktreesMenu)) { screen.sheet = .worktrees }
            Divider()
            Button(UIText(.gitStashMenu)) { screen.sheet = .newStash }.disabled(changes.isEmpty)
            Button(UIText(.gitUndoLastMenu)) { screen.confirmation = GitConfirmation(root: root, kind: .undoCommit) }
                .disabled(git.details[root]?.head == nil)
            Divider()
            Button(UIText(.gitStageAll)) { Task { await git.changePreparation(pending, group: .pending, at: root) } }.disabled(pending.isEmpty)
            Button(UIText(.gitUnstageAll)) { Task { await git.changePreparation(staged, group: .staged, at: root) } }.disabled(staged.isEmpty)
            Button(UIText(.gitDiscardAllMenu), role: .destructive) { screen.confirmation = GitConfirmation(root: root, kind: .discard(pending)) }
                .disabled(pending.isEmpty)
            Divider()
            Button(UIText(.gitShortcutsKey)) { screen.sheet = .shortcuts }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 14)).foregroundStyle(Palette.textSecondary)
                .frame(width: Size.scmRowHeight, height: Size.scmRowHeight)
                .contentShape(Rectangle())
        }
        .clickableCursor()
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(git.busy.contains(root))
        .help(UIText(.gitMoreActions))
        .accessibilityLabel(UIText(.gitMoreActions))
    }
}
