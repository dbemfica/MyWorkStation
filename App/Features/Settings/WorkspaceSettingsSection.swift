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
    @State private var error: AppText?

    var body: some View {
        SettingsPage(title: UIText(.settingsSessionAndGit), subtitle: UIText(.settingsTextGeneratedByTheAgentAnd), padding: padding) {
            SettingsGroup(title: UIText(.settingsGeneratedText)) {
                SettingsToggle(title: UIText(.settingsGenerateTheSessionTitleWithThe),
                               detail: UIText(.settingsAfterTheFirstTurnAShort),
                               isOn: Binding(get: { model.preferences.generateSessionTitles }, set: { v in model.updatePreferences { $0.generateSessionTitles = v } }))
                    .accessibilityIdentifier("generate-titles")
                SettingsPicker(title: UIText(.settingsAgentForAuxiliaryText),
                               detail: UIText(.settingsUsedForTitlesBranchNamesCommit),
                               selection: Binding(
                                   get: { model.preferences.auxiliarySelection?.modelID ?? "" },
                                   set: { id in
                                       let choice = model.auxiliaryModels.first { $0.id == id }
                                       model.updatePreferences { $0.auxiliarySelection = choice.map { AgentSelection(providerID: $0.providerID, modelID: $0.id) } }
                                   })) {
                    Text(UIText(.settingsTheSessionsAgent)).tag("")
                    ForEach(model.auxiliaryModels) { item in
                        Text("\(model.agentShortName(item.providerID)) · \(item.displayName)").tag(item.id)
                    }
                }
                if let notice = model.auxiliaryNotice {
                    SettingsNote(text: notice).settingsRowPadding().accessibilityIdentifier("auxiliary-notice")
                }
            }
            SettingsGroup(title: UIText(.settingsWorktrees)) {
                SettingsRow(title: UIText(.settingsWorktreesWithoutASession),
                            detail: UIText(.settingsTheyreStoredInWorktreeFolderRemovingDeletes(worktreeFolder: model.workspace.worktreeFolder))) {
                    Button(UIText(.settingsSearch)) { Task { await load() } }.buttonStyle(WSButtonStyle())
                }
                if loaded, orphans.isEmpty {
                    SettingsNote(text: UIText(.settingsNoAppWorktreesWithoutASession)).settingsRowPadding()
                }
                ForEach(orphans) { orphan in
                    HStack(spacing: Size.space3) {
                        VStack(alignment: .leading, spacing: Size.space1) {
                            Text(orphan.worktree.branch.map(UIText.verbatim) ?? UIText(.settingsNoBranch)).type(Typo.body)
                            Text(orphan.worktree.path).type(Typo.caption).foregroundStyle(Palette.textSecondary).lineLimit(1).truncationMode(.middle)
                                .help(orphan.worktree.path)
                        }
                        Spacer(minLength: 0)
                        Button(UIText(.settingsRemove179)) { removing = orphan }.buttonStyle(WSButtonStyle())
                            .accessibilityLabel(UIText(.settingsRemoveWorktreeBranch(branch: orphan.worktree.branch ?? orphan.worktree.path)))
                    }
                    .settingsRowPadding()
                }
                if let error { Text(error).type(Typo.metadata).foregroundStyle(Palette.error).settingsRowPadding() }
            }
        }
        .confirmationDialog(UIText(.settingsRemoveWorktree), isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button(UIText(.settingsRemove), role: .destructive) {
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
            Button(UIText(.commonCancel), role: .cancel) {}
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
