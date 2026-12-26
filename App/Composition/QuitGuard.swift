import AppKit

/// Adia o encerramento até a última versão do estado estar gravada.
@MainActor
final class QuitGuard: NSObject, NSApplicationDelegate {
    var model: AppModel?
    /// Pergunta o que fazer quando não foi possível gravar.
    var ask: @MainActor () -> AppModel.QuitChoice = QuitGuard.askInAlert
    /// Resposta ao AppKit quando a gravação termina.
    var reply: (Bool) -> Void = { NSApp.reply(toApplicationShouldTerminate: $0) }
    private var isWaiting = false

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model else { return .terminateNow }
        // Um segundo pedido durante a espera aproveita a resposta do primeiro.
        guard !isWaiting else { return .terminateLater }
        isWaiting = true
        Task {
            let quits = await model.prepareToQuit(ask: ask)
            isWaiting = false
            if !quits { model.updates.quitCancelled() }
            reply(quits)
        }
        return .terminateLater
    }

    private static func askInAlert() -> AppModel.QuitChoice {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Não foi possível salvar as sessões"
        alert.informativeText = "As mudanças mais recentes serão perdidas se você sair agora. Confira o espaço em disco e tente de novo."
        alert.addButton(withTitle: "Tentar de novo")
        let quit = alert.addButton(withTitle: "Sair sem salvar")
        quit.hasDestructiveAction = true
        alert.addButton(withTitle: "Cancelar")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return .retry
        case .alertSecondButtonReturn: return .quitWithoutSaving
        default: return .cancel
        }
    }
}
