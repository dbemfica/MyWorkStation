import SwiftUI
import Domain

struct GitStashesView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let root: String
    @State private var items: [GitStash] = []
    @State private var selected: String?
    @State private var message = ""
    @State private var includeUntracked = false
    @State private var patch: String?
    @State private var error: AppText?
    @State private var pendingDrop: GitStash?

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space3) {
            HStack {
                TextField(UIText(.gitStashMessage), text: $message)
                Toggle(UIText(.gitIncludeNewFiles), isOn: $includeUntracked).clickableCursor()
                Button(UIText(.gitStashChanges)) { run(.save(message, includeUntracked: includeUntracked)) }
                    .clickableCursor()
                    .disabled(model.git.busy.contains(root))
            }
            HSplitView {
                List(items, selection: $selected) { item in
                    VStack(alignment: .leading) {
                        Text(item.message)
                        Text(item.id).font(.caption.monospaced())
                    }
                    .tag(item.id)
                }
                .frame(minWidth: 230)
                ScrollView([.horizontal, .vertical]) {
                    if let patch {
                        Text(patch.utf8.count > 512_000 ? UIText(.gitDiffTooLarge) : .verbatim(patch))
                            .font(.system(.body, design: .monospaced))
                            .textSelection(.enabled)
                    }
                }
                .frame(minWidth: 330)
            }
            if let item = items.first(where: { $0.id == selected }) {
                HStack {
                    Button(UIText(.gitApply)) { run(.apply(item, remove: false)) }.clickableCursor()
                    Button(UIText(.gitApplyAndRemove)) { run(.apply(item, remove: true)) }.clickableCursor()
                    Button(UIText(.gitDeleteMenu), role: .destructive) { pendingDrop = item }.clickableCursor()
                }
                .disabled(model.git.busy.contains(root))
            }
            if let error = error ?? model.git.error { Text(error).foregroundStyle(.secondary) }
            Button(UIText(.commonClose)) { dismiss() }.clickableCursor().keyboardShortcut(.cancelAction)
        }
        .padding(Size.space3)
        .frame(minWidth: 650, minHeight: 420)
        .confirmationDialog(UIText(.gitDeleteStashTitle), isPresented: Binding(
            get: { pendingDrop != nil }, set: { if !$0 { pendingDrop = nil } }
        ), presenting: pendingDrop) { stash in
            Button(UIText(.gitDelete), role: .destructive) { run(.drop(stash)) }
        } message: { stash in
            Text(stash.message)
        }
        .task { await reload() }
        .task(id: items.first(where: { $0.id == selected })?.commit) {
            patch = nil
            guard let item = items.first(where: { $0.id == selected }) else { return }
            do {
                let result = try await model.git.stashDiff(item, at: root)
                if !Task.isCancelled { patch = result }
            } catch {
                if !Task.isCancelled { self.error = WorkspaceErrorText.describe(error) }
            }
        }
    }

    private func run(_ action: GitStashAction) {
        Task { await model.git.updateStash(action, at: root); await reload() }
    }

    private func reload() async {
        do { items = try await model.git.stashes(at: root) }
        catch { self.error = WorkspaceErrorText.describe(error) }
    }
}
