import Foundation

extension AppModel {
    static let releasesPage = URL(string: "https://github.com/dbemfica/MyWorkStation/releases")!

    /// O que o reinício vai interromper, ou `nil` se nada estiver em execução.
    var restartWarning: String? {
        Self.restartWarning(sessions: sessions.sessionIDs.filter { sessions.projection($0).map { $0.isRunning || $0.info.backgroundWork != nil } == true }.count,
                            commands: shellCommands.runningCount)
    }

    static func restartWarning(sessions: Int, commands: Int) -> String? {
        let parts = [
            sessions == 0 ? nil : sessions == 1 ? "1 sessão" : "\(sessions) sessões",
            commands == 0 ? nil : commands == 1 ? "1 comando" : "\(commands) comandos",
        ].compactMap { $0 }
        guard !parts.isEmpty else { return nil }
        let verb = sessions + commands == 1 ? "será" : "serão"
        // Só sessões concordam no feminino; com comandos no meio, vale o masculino.
        let ending = (commands == 0 ? "interrompida" : "interrompido") + (sessions + commands == 1 ? "" : "s")
        return "\(parts.joined(separator: " e ")) em execução \(verb) \(ending)."
    }
}
