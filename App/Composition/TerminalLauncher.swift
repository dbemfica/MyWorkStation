import AppKit
import Domain

extension AppText {
    static let terminalLoginFinished = AppText("app.terminalLoginFinished", "Concluído. Volte ao My Workstation e use Testar conexão.")
}

/// Abre o Terminal com um comando oficial de login, por ação explícita do usuário.
/// `finished` é o aviso mostrado no fim. Cada argumento é citado individualmente; nenhum texto livre é interpolado.
enum TerminalLauncher {
    static func quote(_ arg: String) -> String { "'" + arg.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    static func open(_ command: [String], finished: String) {
        let script = "#!/bin/zsh\n" + command.map(quote).joined(separator: " ")
            + "\necho\necho \(quote(finished))\n"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("my-workstation-login-\(UUID().uuidString).command")
        do {
            try script.write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
            let terminal = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
            NSWorkspace.shared.open([url], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
        } catch {
            NSLog("My Workstation: não foi possível abrir o Terminal.")
        }
    }
}
