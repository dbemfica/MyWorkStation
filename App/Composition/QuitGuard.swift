import AppKit

/// Adia o encerramento até a última versão do estado estar gravada.
@MainActor
final class QuitGuard: NSObject, NSApplicationDelegate {
    var model: AppModel?
    /// Pergunta o que fazer quando não foi possível gravar.
    lazy var ask: @MainActor () -> AppModel.QuitChoice = { [weak self] in Self.askInAlert(self?.model) }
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

    private static func askInAlert(_ model: AppModel?) -> AppModel.QuitChoice {
        func text(_ text: UIText) -> String { model?.text(text) ?? text.resolved(in: Locale(identifier: "pt_BR")) }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = text(UIText(.quitSaveFailed))
        alert.informativeText = text(UIText(.quitSaveFailedDetail))
        alert.addButton(withTitle: text(UIText(.quitRetry)))
        let quit = alert.addButton(withTitle: text(UIText(.quitWithoutSaving)))
        quit.hasDestructiveAction = true
        alert.addButton(withTitle: text(UIText(.commonCancel)))
        switch alert.runModal() {
        case .alertFirstButtonReturn: return .retry
        case .alertSecondButtonReturn: return .quitWithoutSaving
        default: return .cancel
        }
    }
}
