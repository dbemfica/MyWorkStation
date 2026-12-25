import SwiftUI
import Domain

/// Seletor de branches e tags. Digitar um nome novo cria a branch.
struct GitBranchPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let root: String
    @State private var references: [GitReference] = []
    @State private var query = ""
    @State private var failure: String?
    @State private var isLoading = true
    @State private var prompt: Prompt?
    @State private var name = ""
    @FocusState private var isSearching: Bool

    private enum Prompt {
        case rename(GitReference), tag

        var title: String {
            switch self {
            case .rename(let branch): "Renomear \(branch.name)"
            case .tag: "Criar tag no commit atual"
            }
        }
    }

    private var git: GitController { model.git }

    var body: some View {
        let found = GitReferenceSearch(references, query: query)
        VStack(spacing: 0) {
            HStack(spacing: Size.space2) {
                Image(systemName: "magnifyingglass").foregroundStyle(Palette.textSecondary).accessibilityHidden(true)
                TextField("Buscar branch ou tag, ou digitar um nome novo…", text: $query,
                          prompt: Text("Buscar branch ou tag, ou digitar um nome novo…").foregroundStyle(Palette.textTertiary))
                    .textFieldStyle(.plain).type(Typo.body)
                    .focused($isSearching)
                    .accessibilityIdentifier("git-branch-search")
                    .onSubmit { if let first = found.branches.first ?? found.remotes.first ?? found.tags.first { checkout(first) } else if let name = found.newBranch { create(name) } }
                Button("Criar tag…") { name = ""; prompt = .tag }.buttonStyle(WSButtonStyle(variant: .link))
                IconButton(symbol: "xmark", label: "Fechar", size: Size.scmRowHeight) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(Size.space3)
            Divider().overlay(Palette.separator)
            if let failure { InlineNotice(tone: .error, title: failure).padding(Size.space3) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if let name = found.newBranch {
                        row(symbol: "plus", title: "Criar branch \(name)", meta: "de \(current)", isCurrent: false) { create(name) }
                    }
                    section("Branches locais", found.branches)
                    section("Remotas", found.remotes)
                    section("Tags", found.tags)
                    if found.isEmpty, !isLoading { EmptyState(message: "Nenhuma branch encontrada.").padding(.horizontal, Size.space3) }
                }
                .padding(Size.space2)
            }
        }
        .frame(width: 520, height: 440)
        .background(Palette.surface)
        .task { await load() }
        .onAppear { isSearching = true }
        .alert(prompt?.title ?? "", isPresented: Binding(get: { prompt != nil }, set: { if !$0 { prompt = nil } }), presenting: prompt) { prompt in
            TextField("Nome", text: $name)
            Button("Cancelar", role: .cancel) {}
            Button("Confirmar") {
                switch prompt {
                case .rename(let branch): run(.renameBranch(branch.name, to: name))
                case .tag: run(.createTag(name))
                }
            }
        }
    }

    private var current: String { git.statuses[root]?.branch ?? "" }

    @ViewBuilder private func section(_ title: String, _ items: [GitReference]) -> some View {
        if !items.isEmpty {
            Text(title).type(Typo.caption).foregroundStyle(Palette.textSecondary)
                .padding(.horizontal, Size.space2).padding(.top, Size.space2)
                .accessibilityAddTraits(.isHeader)
            ForEach(items) { reference in
                let isCurrent = reference.kind == .branch && reference.name == current
                row(symbol: reference.kind == .tag ? "tag" : "arrow.triangle.branch", title: reference.name,
                    meta: isCurrent ? "atual" : reference.date.map(GitDates.relative) ?? "", isCurrent: isCurrent) { checkout(reference) }
                    .contextMenu { actions(reference, isCurrent: isCurrent) }
                    .overlay(alignment: .trailing) { menu(reference, isCurrent: isCurrent) }
            }
        }
    }

    private func row(symbol: String, title: String, meta: String, isCurrent: Bool, action: @escaping () -> Void) -> some View {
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
        .accessibilityLabel("Ações para \(reference.name)")
    }

    @ViewBuilder private func actions(_ reference: GitReference, isCurrent: Bool) -> some View {
        if !isCurrent {
            Button("Trocar") { checkout(reference) }.clickableCursor()
            Button("Comparar com HEAD") { git.screen.sheet = .compare(reference) }.clickableCursor()
            Button("Merge em \(current)") { run(.merge(reference), closes: true) }.clickableCursor()
            Button("Rebase de \(current) sobre ela") { run(.rebase(reference), closes: true) }.clickableCursor()
        }
        if reference.kind == .branch {
            Button("Renomear…") { name = reference.name; prompt = .rename(reference) }.clickableCursor()
            // O Git recusa excluir uma branch com commits que não foram mesclados.
            if !isCurrent { Button("Excluir branch", role: .destructive) { run(.deleteBranch(reference.name)) }.clickableCursor() }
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
        catch { failure = error.localizedDescription }
        isLoading = false
    }
}
