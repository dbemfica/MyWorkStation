import SwiftUI
import Domain

/// Comandos da barra de menus. As ações ficam no `AppModel`, testáveis sem a barra.
struct WorkstationCommands: Commands {
    let model: AppModel

    /// ⌘ + Enter: envio normal ou, com o agente trabalhando, o oposto da preferência.
    private var sendTitle: String {
        if model.sessions.selectedSessionID.flatMap({ model.sessions.projection($0) })?.draftMode.isShell == true { return "Executar no terminal" }
        guard let id = model.sessions.selectedSessionID, let action = model.sessions.pendingSubmitAction(id, alternate: true) else { return "Enviar" }
        return action == .steer ? "Orientar o turno em andamento" : "Colocar na fila"
    }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Nova sessão…") { model.requestNewSession() }
            Button("Nova sessão em worktree…") { model.workspaceSheet = .newWorktree }
                .keyboardShortcut("n", modifiers: [.command, .option])
                .keyboardShortcut("n", modifiers: .command)
        }
        CommandMenu("Sessão") {
            Button(sendTitle) { model.send(alternate: true) }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!(model.sessions.selectedSessionID.map { model.canSubmitDraft($0) } ?? false))
            Button("Trocar modo de permissão") { model.cyclePermissionMode() }
                .keyboardShortcut("a", modifiers: [.command, .shift])
                .disabled(model.sessions.selectedSessionID == nil)
            Button("Selecionar agente e modelo") {
                model.connectors.navigate(to: .agents)
                model.isModelPickerPresented = true
            }
            .keyboardShortcut("m", modifiers: [.command, .shift])
            Button("Guardar rascunho") { model.stashOrShowDrafts() }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(model.sessions.selectedSessionID == nil)
                .help("Guarda o rascunho e o contexto; com o compositor vazio, mostra os rascunhos guardados")
            Button("Rascunhos guardados…") { model.isStashPresented = true }
                .disabled(model.sessions.selectedSessionID == nil)
            Button("Mudanças da sessão…") {
                if let id = model.sessions.selectedSessionID { model.workspaceSheet = .changes(id, .session) }
            }
            .keyboardShortcut("d", modifiers: [.command, .shift])
            .disabled(model.sessions.selectedInfo?.workingDirectory == nil)
            Button(model.sessions.selectedSessionID.map { model.panels.state(for: $0).isVisible } == true ? "Ocultar painel lateral" : "Mostrar painel lateral") {
                model.toggleSidePanel()
            }
            .keyboardShortcut("b", modifiers: [.command, .option])
            .disabled(model.sessions.selectedSessionID == nil)
            Button("Reiniciar sessão do agente") { model.restartAgentSession() }
                .disabled(!(model.sessions.selectedSessionID.map { model.sessions.canRestartAgentSession($0) } ?? false))
                .help("Reabre a sessão do agente no próximo turno para carregar skills, plugins e MCP novos")
            Divider()
            Button("Interromper execução") {
                if let id = model.sessions.selectedSessionID { Task { await model.sessions.cancel(id) } }
            }
            .keyboardShortcut(".", modifiers: .command)
            .disabled(!(model.sessions.selectedInfo.map { $0.status.isActive || $0.isAwaitingBackground } ?? false))
        }
        CommandGroup(after: .sidebar) {
            Button("Uso") { model.connectors.navigate(to: .usage) }
                .keyboardShortcut("u", modifiers: .command)
            Button(model.preferences.sidebarCollapsed ? "Mostrar sessões" : "Ocultar sessões") {
                model.updatePreferences { $0.sidebarCollapsed.toggle() }
            }
            .keyboardShortcut("s", modifiers: [.command, .control])
        }
    }
}
