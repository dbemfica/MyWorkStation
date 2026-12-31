import SwiftUI
import Domain

/// Comandos da barra de menus. As ações ficam no `AppModel`, testáveis sem a barra.
struct WorkstationCommands: Commands {
    let model: AppModel

    /// ⌘ + Enter: envio normal ou, com o agente trabalhando, o oposto da preferência.
    private var sendTitle: UIText {
        if model.sessions.selectedSessionID.flatMap({ model.sessions.projection($0) })?.draftMode.isShell == true { return UIText(.settingsRunInTerminal) }
        guard let id = model.sessions.selectedSessionID, let action = model.sessions.pendingSubmitAction(id, alternate: true) else { return UIText(.settingsSend) }
        return action == .steer ? UIText(.settingsSteerTheCurrentTurn) : UIText(.settingsAddToQueue)
    }

    private var isPanelVisible: Bool { model.sessions.selectedSessionID.map { model.panels.state(for: $0).isVisible } ?? false }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button(model.text(UIText(.settingsNewSession))) { model.requestNewSession() }
            Button(model.text(UIText(.settingsNewSessionInWorktree))) { model.workspaceSheet = .newWorktree }
                .keyboardShortcut("n", modifiers: [.command, .option])
                .keyboardShortcut("n", modifiers: .command)
        }
        CommandMenu(model.text(UIText(.settingsSession))) {
            Button(model.text(sendTitle)) { model.send(alternate: true) }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!(model.sessions.selectedSessionID.map { model.canSubmitDraft($0) } ?? false))
            Button(model.text(UIText(.settingsSwitchPermissionMode))) { model.cyclePermissionMode() }
                .keyboardShortcut("a", modifiers: [.command, .shift])
                .disabled(model.sessions.selectedSessionID == nil)
            Button(model.text(UIText(.settingsSelectAgentAndModel))) {
                model.connectors.navigate(to: .agents)
                model.isModelPickerPresented = true
            }
            .keyboardShortcut("m", modifiers: [.command, .shift])
            Button(model.text(UIText(.settingsSaveDraft))) { model.stashOrShowDrafts() }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(model.sessions.selectedSessionID == nil)
                .help(model.text(UIText(.settingsSavesTheDraftAndItsContext)))
            Button(model.text(UIText(.settingsSavedDrafts))) { model.isStashPresented = true }
                .disabled(model.sessions.selectedSessionID == nil)
            Button(model.text(UIText(.settingsSessionChanges))) {
                if let id = model.sessions.selectedSessionID { model.workspaceSheet = .changes(id, .session) }
            }
            .keyboardShortcut("d", modifiers: [.command, .shift])
            .disabled(model.sessions.selectedInfo?.workingDirectory == nil)
            Button(model.text(isPanelVisible ? UIText(.settingsHideSidePanel) : UIText(.settingsShowSidePanel))) {
                model.toggleSidePanel()
            }
            .keyboardShortcut("b", modifiers: [.command, .option])
            .disabled(model.sessions.selectedSessionID == nil)
            Button(model.text(UIText(.settingsRestartAgentSession))) { model.restartAgentSession() }
                .disabled(!(model.sessions.selectedSessionID.map { model.sessions.canRestartAgentSession($0) } ?? false))
                .help(model.text(UIText(.settingsReopensTheAgentSessionOnThe)))
            Divider()
            Button(model.text(UIText(.settingsInterruptRun))) {
                if let id = model.sessions.selectedSessionID { Task { await model.sessions.cancel(id) } }
            }
            .keyboardShortcut(".", modifiers: .command)
            .disabled(!(model.sessions.selectedInfo?.canInterrupt ?? false))
        }
        CommandGroup(after: .sidebar) {
            Button(model.text(UIText(.settingsUsage))) { model.connectors.navigate(to: .usage) }
                .keyboardShortcut("u", modifiers: .command)
            Button(model.preferences.sidebarCollapsed ? model.text(UIText(.settingsShowSessions)) : model.text(UIText(.settingsHideSessions))) {
                model.updatePreferences { $0.sidebarCollapsed.toggle() }
            }
            .keyboardShortcut("s", modifiers: [.command, .control])
        }
    }
}
