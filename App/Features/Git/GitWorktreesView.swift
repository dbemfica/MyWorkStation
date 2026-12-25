import SwiftUI
import AppKit
import Domain

struct GitWorktreesView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let root: String
    @State private var entries: [GitWorktree] = []
    @State private var selected: String?
    @State private var branch = ""
    @State private var confirmingRemoval = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space3) {
            Text("Worktrees").font(.headline)
            List(entries, selection: $selected) { worktree in
                VStack(alignment: .leading) {
                    Text(worktree.path)
                    Text((worktree.branch ?? "HEAD destacado") + (worktree.path == root ? " · Atual" : ""))
                        .font(.caption)
                }
                .tag(worktree.path)
            }
            HStack {
                TextField("Branch da nova worktree", text: $branch)
                Button("Criar…") { create() }.clickableCursor().disabled(branch.isEmpty || model.git.busy.contains(root))
            }
            if let selected {
                HStack {
                    Button("Abrir worktree") {
                        Task { await model.git.open(selected); dismiss() }
                    }
                    .clickableCursor()
                    Button("Remover worktree…", role: .destructive) { confirmingRemoval = true }
                        .clickableCursor()
                        .disabled(selected == root || model.git.busy.contains(root))
                }
                .confirmationDialog("Remover a worktree?", isPresented: $confirmingRemoval) {
                    Button("Remover", role: .destructive) {
                        Task { await model.git.removeWorktree(selected, at: root); await reload() }
                    }
                } message: {
                    Text(selected)
                }
            }
            if let error = error ?? model.git.error { Text(error).foregroundStyle(.secondary) }
            Button("Fechar") { dismiss() }.clickableCursor().keyboardShortcut(.cancelAction)
        }
        .padding(Size.space3)
        .frame(minWidth: 550, minHeight: 400)
        .task { await reload() }
    }

    private func create() {
        guard !model.composition.uiTesting else { return }
        let panel = NSSavePanel()
        panel.title = "Pasta da worktree"
        guard panel.runModal() == .OK, let path = panel.url?.path else { return }
        let name = branch
        Task { await model.git.addWorktree(path, branch: name, at: root); await reload() }
    }

    private func reload() async {
        do { entries = try await model.git.worktrees(at: root) }
        catch { self.error = error.localizedDescription }
    }
}
