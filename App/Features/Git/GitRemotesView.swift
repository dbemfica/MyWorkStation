import SwiftUI
import Domain

struct GitRemotesView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let root: String
    let branch: String?
    @State private var remotes: [String] = []
    @State private var selected: String?
    @State private var name = ""
    @State private var url = ""
    @State private var error: String?
    @State private var lease: Lease?

    private struct Lease {
        let remote: String
        let branch: String
        let expected: String
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space3) {
            Text("Remotos").font(.headline)
            List(remotes, id: \.self, selection: $selected) { remote in
                Text(remote).tag(remote)
            }
            HStack {
                TextField("Nome", text: $name)
                TextField("URL do remoto", text: $url)
                Button("Adicionar") { run(.add(name: name, url: url)) }
                    .clickableCursor()
                    .disabled(name.isEmpty || url.isEmpty)
                if let selected {
                    Button("Alterar URL") { run(.setURL(name: selected, url: url)) }.clickableCursor().disabled(url.isEmpty)
                }
            }
            .disabled(model.git.busy.contains(root))
            HStack {
                Button("Pull") { run(.pull) }.clickableCursor()
                Button("Push") { run(.push) }.clickableCursor()
                if let selected {
                    Button("Fetch") { run(.fetch(selected)) }.clickableCursor()
                    if let branch {
                        Button("Publicar branch") { run(.publish(remote: selected, branch: branch)) }.clickableCursor()
                        Button("Push forçado…") { loadLease(remote: selected, branch: branch) }.clickableCursor()
                    }
                }
            }
            .disabled(model.git.busy.contains(root))
            if model.git.busy.contains(root) { ProgressView("Executando operação Git") }
            if let error = error ?? model.git.error { Text(error).foregroundStyle(.secondary) }
            Button("Fechar") { dismiss() }.clickableCursor().keyboardShortcut(.cancelAction)
        }
        .padding(Size.space3)
        .frame(minWidth: 620, minHeight: 370)
        .confirmationDialog("Forçar push com verificação do remoto?", isPresented: Binding(
            get: { lease != nil }, set: { if !$0 { lease = nil } }
        ), presenting: lease) { lease in
            Button("Confirmar push forçado", role: .destructive) {
                run(.forcePush(remote: lease.remote, branch: lease.branch, expected: lease.expected))
            }
        } message: { lease in
            Text("A branch \(lease.branch) no remoto \(lease.remote) só será atualizada se ainda apontar para \(lease.expected.prefix(12)).")
        }
        .task { await reload() }
    }

    private func loadLease(remote: String, branch: String) {
        Task {
            do {
                let expected = try await model.git.remoteRevision(remote: remote, branch: branch, at: root)
                lease = Lease(remote: remote, branch: branch, expected: expected)
            } catch {
                self.error = "Busque a branch no remoto selecionado para obter sua revisão atual."
            }
        }
    }

    private func run(_ action: GitRemoteAction) {
        Task {
            error = nil
            await model.git.updateRemote(action, at: root)
            await reload()
        }
    }

    private func reload() async {
        do { remotes = try await model.git.remotes(at: root) }
        catch { self.error = error.localizedDescription }
    }
}
