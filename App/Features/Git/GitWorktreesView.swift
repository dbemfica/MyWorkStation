import SwiftUI
import AppKit
import Domain

/// Worktrees do repositório, com o que falta levar de cada uma para a branch principal.
struct GitWorktreesView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let root: String
    @State private var entries: [GitWorktreeEntry] = []
    @State private var isLoading = true
    @State private var branch = ""
    @State private var removing: GitWorktreeEntry?
    @State private var failure: String?

    private var git: GitController { model.git }
    private var isBusy: Bool { git.busy.contains(root) }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                SectionTitle(text: "Worktrees")
                Spacer()
                IconButton(symbol: "xmark", label: "Fechar", size: Size.scmRowHeight, iconSize: 14) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(Size.space4)
            Divider().overlay(Palette.separator)
            if let failure = failure ?? git.error { InlineNotice(tone: .error, title: failure).padding(Size.space3) }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(entries) { entry in
                        row(entry)
                        Divider().overlay(Palette.separator)
                    }
                }
                if isLoading { ProgressView().controlSize(.small).padding(Size.space5).accessibilityLabel("Carregando worktrees") }
            }
            Divider().overlay(Palette.separator)
            HStack(spacing: Size.space2) {
                TextField("Branch da nova worktree", text: $branch, prompt: Text("Branch da nova worktree").foregroundStyle(Palette.textTertiary))
                    .textFieldStyle(.plain).type(Typo.body)
                    .padding(.horizontal, 10)
                    .frame(height: Size.controlMinHeight)
                    .gitField()
                Button("Criar…") { create() }.clickableCursor().buttonStyle(WSButtonStyle()).disabled(branch.isEmpty || isBusy)
            }
            .padding(Size.space3)
        }
        .frame(width: 620, height: 440)
        .background(Palette.surface)
        .task { await reload() }
        .confirmationDialog("Remover a worktree?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            presenting: removing) { entry in
            Button("Remover", role: .destructive) {
                Task { await git.removeWorktree(entry.path, at: root); await reload() }
            }
        } message: { entry in Text(entry.path) }
    }

    private func row(_ entry: GitWorktreeEntry) -> some View {
        let isCurrent = entry.path == root
        return HStack(spacing: Size.space3) {
            Image(systemName: entry.path == entries.first?.path ? "folder" : "arrow.triangle.branch").font(.system(size: 13))
                .foregroundStyle(isCurrent ? Palette.accent : Palette.textSecondary).frame(width: 16).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.branch ?? "HEAD destacado").type(Typo.body).foregroundStyle(isCurrent ? Palette.accent : Palette.text)
                    .lineLimit(1).truncationMode(.middle)
                HStack(spacing: Size.space1) {
                    Text((entry.path as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.head)
                    if entry.pending > 0 {
                        Text("· \(entry.pending) sem commit").foregroundStyle(Palette.warning).fixedSize()
                    }
                }
                .type(Typo.caption).foregroundStyle(Palette.textSecondary)
            }
            .help(entry.path)
            Spacer(minLength: Size.space2)
            if isCurrent { Text("atual").type(Typo.caption).foregroundStyle(Palette.textSecondary) }
            merge(entry)
            Menu {
                Button("Abrir worktree") { Task { await git.open(entry.path); dismiss() } }.disabled(isCurrent)
                Button("Remover worktree…", role: .destructive) { removing = entry }
                    .disabled(isCurrent || entry.path == entries.first?.path || isBusy)
            } label: {
                Image(systemName: "ellipsis").foregroundStyle(Palette.textSecondary).frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .clickableCursor()
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("Ações para \(entry.branch ?? entry.path)")
        }
        .padding(.horizontal, Size.space4)
        .frame(minHeight: 52)
        .background(isCurrent ? Palette.selection : .clear)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private func merge(_ entry: GitWorktreeEntry) -> some View {
        if let branch = entry.branch, let destination = entry.destination, branch != destination, let commits = entry.commits {
            if commits > 0 {
                let offer = GitMergeOffer(source: branch, destination: destination, commits: commits)
                Text("\(commits) \(commits == 1 ? "commit" : "commits")").type(Typo.caption).foregroundStyle(Palette.textSecondary).fixedSize()
                Button(offer.actionLabel) { git.screen.sheet = .merge(source: branch) }
                    .clickableCursor()
                    .buttonStyle(GitSmallButtonStyle(color: Palette.accent))
                    .disabled(isBusy)
                    .accessibilityLabel("Merge de \(branch) na \(destination)…")
            } else {
                Label("já está na \(destination)", systemImage: "checkmark").type(Typo.caption).foregroundStyle(Palette.textSecondary).fixedSize()
            }
        }
    }

    private func create() {
        guard !model.composition.uiTesting else { return }
        let panel = NSSavePanel()
        panel.title = "Pasta da worktree"
        guard panel.runModal() == .OK, let path = panel.url?.path else { return }
        let name = branch
        Task {
            await git.addWorktree(path, branch: name, at: root)
            if git.error == nil { branch = "" }
            await reload()
        }
    }

    private func reload() async {
        do { entries = try await git.worktreeEntries(at: root) }
        catch { failure = error.localizedDescription }
        isLoading = false
    }
}
