import SwiftUI
import Domain
import Application

/// Configurações → Sessão e Git: textos gerados pelo agente e limpeza de worktrees do app.
struct WorkspaceSettingsSection: View {
    @Environment(AppModel.self) private var model
    let padding: CGFloat
    @State private var orphans: [OrphanWorktree] = []
    @State private var removing: OrphanWorktree?
    @State private var loaded = false
    @State private var error: String?

    var body: some View {
        SettingsPage(title: "Sessão e Git", subtitle: "Textos gerados pelo agente e limpeza das worktrees do app.", padding: padding) {
            SettingsGroup(title: "Textos gerados") {
                SettingsToggle(title: "Gerar o título da sessão com o agente",
                               detail: "Depois do primeiro turno, um turno curto e sem ferramentas sugere o título. Desligado, o título é a primeira linha da mensagem.",
                               isOn: Binding(get: { model.preferences.generateSessionTitles }, set: { v in model.updatePreferences { $0.generateSessionTitles = v } }))
                    .accessibilityIdentifier("generate-titles")
                SettingsPicker(title: "Agente dos textos auxiliares",
                               detail: "Usado para título, nome de branch, mensagem de commit e texto de PR, pela mesma CLI já autenticada.",
                               selection: Binding(
                                   get: { model.preferences.auxiliarySelection?.modelID ?? "" },
                                   set: { id in
                                       let choice = model.auxiliaryModels.first { $0.id == id }
                                       model.updatePreferences { $0.auxiliarySelection = choice.map { AgentSelection(providerID: $0.providerID, modelID: $0.id) } }
                                   })) {
                    Text("O agente da sessão").tag("")
                    ForEach(model.auxiliaryModels) { item in
                        Text("\(model.agentShortName(item.providerID)) · \(item.displayName)").tag(item.id)
                    }
                }
                if let notice = model.auxiliaryNotice {
                    SettingsNote(text: notice).settingsRowPadding().accessibilityIdentifier("auxiliary-notice")
                }
            }
            SettingsGroup(title: "Worktrees") {
                SettingsRow(title: "Worktrees sem sessão",
                            detail: "Ficam em \(model.workspace.worktreeFolder). Remover apaga a pasta do worktree; a branch continua no repositório.") {
                    Button("Procurar") { Task { await load() } }.buttonStyle(WSButtonStyle())
                }
                if loaded, orphans.isEmpty {
                    SettingsNote(text: "Nenhum worktree do app sem sessão.").settingsRowPadding()
                }
                ForEach(orphans) { orphan in
                    HStack(spacing: Size.space3) {
                        VStack(alignment: .leading, spacing: Size.space1) {
                            Text(orphan.worktree.branch ?? "(sem branch)").type(Typo.body)
                            Text(orphan.worktree.path).type(Typo.caption).foregroundStyle(Palette.textSecondary).lineLimit(1).truncationMode(.middle)
                                .help(orphan.worktree.path)
                        }
                        Spacer(minLength: 0)
                        Button("Remover…") { removing = orphan }.buttonStyle(WSButtonStyle())
                            .accessibilityLabel("Remover worktree \(orphan.worktree.branch ?? orphan.worktree.path)")
                    }
                    .settingsRowPadding()
                }
                if let error { Text(error).type(Typo.metadata).foregroundStyle(Palette.error).settingsRowPadding() }
            }
        }
        .confirmationDialog("Remover worktree?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Remover", role: .destructive) {
                guard let orphan = removing else { return }
                Task {
                    do {
                        try await model.workspace.removeWorktree(orphan)
                        await load()
                    } catch {
                        self.error = WorkspaceErrorText.describe(error)
                    }
                }
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text(removing?.worktree.path ?? "")
        }
    }

    private func load() async {
        let roots = model.sessions.infos.compactMap(\.workingDirectory)
        orphans = await model.workspace.orphanWorktrees(repositories: Array(Set(roots)))
        loaded = true
    }
}
