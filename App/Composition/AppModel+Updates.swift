import Foundation

extension AppModel {
    static let releasesPage = URL(string: "https://github.com/dbemfica/MyWorkStation/releases")!

    /// O que o reinício vai interromper, ou `nil` se nada estiver em execução.
    var restartWarning: UIText? {
        Self.restartWarning(sessions: sessions.sessionIDs.filter { sessions.projection($0).map { $0.isRunning || $0.info.backgroundWork != nil } == true }.count,
                            commands: shellCommands.runningCount)
    }

    static func restartWarning(sessions: Int, commands: Int) -> UIText? {
        switch (sessions, commands) {
        case (0, 0): nil
        case (_, 0): UIText(.appSessionsRunning(count: sessions))
        case (0, _): UIText(.appCommandsRunning(count: commands))
        default: UIText { text in
            .appBothRunning(sessions: text(UIText(.appSessionCount(count: sessions))), commands: text(UIText(.appCommandCount(count: commands))))
        }
        }
    }
}
