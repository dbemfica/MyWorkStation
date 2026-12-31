import SwiftUI
import Domain

/// Seletor de branches e tags. Digitar um nome novo cria a branch.
struct GitBranchPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let root: String
    @State private var references: [GitReference] = []
    @State private var query = ""
    @State private var failure: AppText?
    @State private var isLoading = true
    @State private var prompt: Prompt?
    @State private var name = ""
    @FocusState private var isSearching: Bool

    private enum Prompt {
        case rename(GitReference), tag

        var title: UIText {
            switch self {
            case .rename(let branch): UIText(.gitRenameNamed(name: branch.name))
            case .tag: UIText(.gitTagCurrentCommit)
            }
        }
    }

    private var git: GitController { model.git }

    var body: some View {
        let found = GitReferenceSearch(references, query: query)
        VStack(spacing: 0) {
            HStack(spacing: Size.space2) {
                Image(systemName: "magnifyingglass").foregroundStyle(Palette.textSecondary).accessibilityHidden(true)
                TextField(UIText(.gitBranchSearchPlaceholder), text: $query,
                          prompt: Text(UIText(.gitBranchSearchPlaceholder)).foregroundStyle(Palette.textTertiary))
                    .textFieldStyle(.plain).type(Typo.body)
                    .focused($isSearching)
                    .accessibilityIdentifier("git-branch-search")
                    .onSubmit { if let first = found.branches.first ?? found.remotes.first ?? found.tags.first { checkout(first) } else if let name = found.newBranch { create(name) } }
                Button(UIText(.gitCreateTagMenu)) { name = ""; prompt = .tag }.buttonStyle(WSButtonStyle(variant: .link))
                IconButton(symbol: "xmark", label: UIText(.commonClose), size: Size.scmRowHeight) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(Size.space3)
            Divider().overlay(Palette.separator)
            if let failure { InlineNotice(tone: .error, title: UIText(failure)).padding(Size.space3) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if let name = found.newBranch {
                        row(symbol: "plus", title: UIText(.gitCreateBranchNamed(name: name)), meta: UIText(.gitFromBranch(name: current)), isCurrent: false) { create(name) }
                    }
                    section(UIText(.gitLocalBranches), found.branches)
                    section(UIText(.gitRemoteBranches), found.remotes)
                    section(UIText(.gitTags), found.tags)
                    if found.isEmpty, !isLoading { EmptyState(message: UIText(.gitNoBranchFound)).padding(.horizontal, Size.space3) }
                }
                .padding(Size.space2)
            }
        }
        .frame(width: 520, height: 440)
        .background(Palette.surface)
        .task { await load() }
        .onAppear { isSearching = true }
        .alert(prompt?.title ?? .verbatim(""), isPresented: Binding(get: { prompt != nil }, set: { if !$0 { prompt = nil } }), presenting: prompt) { prompt in
            TextField(UIText(.gitName), text: $name)
            Button(UIText(.commonCancel), role: .cancel) {}
            Button(UIText(.gitConfirm)) {
                switch prompt {
                case .rename(let branch): run(.renameBranch(branch.name, to: name))
                case .tag: run(.createTag(name))
                }
            }
        }
    }

    private var current: String { git.statuses[root]?.branch ?? "" }

    @ViewBuilder private func section(_ title: UIText, _ items: [GitReference]) -> some View {
        if !items.isEmpty {
            Text(title).type(Typo.caption).foregroundStyle(Palette.textSecondary)
                .padding(.horizontal, Size.space2).padding(.top, Size.space2)
                .accessibilityAddTraits(.isHeader)
            ForEach(items) { reference in
                let isCurrent = reference.kind == .branch && reference.name == current
                row(symbol: reference.kind == .tag ? "tag" : "arrow.triangle.branch", title: .verbatim(reference.name),
                    meta: isCurrent ? UIText(.gitCurrentWorktree) : reference.date.map(GitDates.relative) ?? .verbatim(""), isCurrent: isCurrent) { checkout(reference) }
                    .contextMenu { actions(reference, isCurrent: isCurrent) }
                    .overlay(alignment: .trailing) { menu(reference, isCurrent: isCurrent) }
            }
        }
    }

    private func row(symbol: String, title: UIText, meta: UIText, isCurrent: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Size.space2) {
                Image(systemName: symbol).font(.system(size: 12)).foregroundStyle(isCurrent ? Palette.accent : Palette.textSecondary).frame(width: 16)
                Text(title).type(Typo.body).foregroundStyle(isCurrent ? Palette.accent : Palette.text).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: Size.space2)
                Text(meta).type(Typo.caption).foregroundStyle(Palette.textTertiary)
            }
            .padding(.leading, Size.space2)
            .padding(.trailing, 34)
            .frame(height: Size.controlMinHeight)
            .background(RoundedRectangle(cornerRadius: Size.radiusControl).fill(isCurrent ? Palette.selection : .clear))
            .contentShape(Rectangle())
        }
        .clickableCursor()
        .buttonStyle(PressFeedbackStyle())
        .focusRing()
        .disabled(git.busy.contains(root))
    }

    private func menu(_ reference: GitReference, isCurrent: Bool) -> some View {
        Menu { actions(reference, isCurrent: isCurrent) } label: {
            Image(systemName: "ellipsis").foregroundStyle(Palette.textSecondary).frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .clickableCursor()
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .padding(.trailing, 2)
        .accessibilityLabel(UIText(.gitActionsFor(name: reference.name)))
    }

    @ViewBuilder private func actions(_ reference: GitReference, isCurrent: Bool) -> some View {
        if !isCurrent {
            Button(UIText(.gitSwitch)) { checkout(reference) }.clickableCursor()
            Button(UIText(.gitCompareWithHead)) { git.screen.sheet = .compare(reference) }.clickableCursor()
            Button(UIText(.gitMergeInto(current: current))) { run(.merge(reference), closes: true) }.clickableCursor()
            Button(UIText(.gitRebaseOnto(current: current))) { run(.rebase(reference), closes: true) }.clickableCursor()
        }
        if reference.kind == .branch {
            Button(UIText(.gitRenameMenu)) { name = reference.name; prompt = .rename(reference) }.clickableCursor()
            // O Git recusa excluir uma branch com commits que não foram mesclados.
            if !isCurrent { Button(UIText(.gitDeleteBranch), role: .destructive) { run(.deleteBranch(reference.name)) }.clickableCursor() }
        }
    }

    private func checkout(_ reference: GitReference) {
        let references = references
        dismiss()
        Task { await git.checkout(reference, among: references, at: root) }
    }

    private func create(_ name: String) { run(.createAndSwitch(name), closes: true) }

    private func run(_ action: GitReferenceAction, closes: Bool = false) {
        if closes { dismiss() }
        Task {
            await git.updateReference(action, at: root)
            failure = git.error
            await load()
        }
    }

    private func load() async {
        do { references = try await git.references(at: root) }
        catch { failure = WorkspaceErrorText.describe(error) }
        isLoading = false
    }
}
