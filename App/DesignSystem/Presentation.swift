import SwiftUI
import Domain
import Application

extension SessionStatus {
    var label: UIText {
        switch self {
        case .available: UIText(.commonAvailable)
        case .running: UIText(.commonRunning)
        case .awaitingAction: UIText(.commonAwaitingAction)
        case .paused: UIText(.commonPaused)
        case .completed: UIText(.commonCompleted)
        case .failed: UIText(.commonFailed)
        }
    }
    /// Cada estado tem forma própria, além da cor.
    var symbol: String {
        switch self {
        case .available: "circle.fill"
        case .running: "circle.dotted.circle"
        case .awaitingAction: "exclamationmark.circle.fill"
        case .paused: "pause.circle.fill"
        case .completed: "checkmark.circle.fill"
        case .failed: "xmark.octagon.fill"
        }
    }
    var tone: Tone {
        switch self {
        case .available: .good
        case .running: .busy
        case .awaitingAction: .approval
        case .paused: .paused
        case .completed: .good
        case .failed: .error
        }
    }
}

extension ConnectionState {
    var label: UIText {
        switch self {
        case .disconnected: UIText(.commonDisconnected)
        case .checking: UIText(.commonChecking)
        case .toolMissing(let tool): UIText(.commonToolNotFound(tool: tool))
        case .incompatibleVersion(let found, let required): UIText { text in .commonIncompatibleVersionFoundRequiresRequired(found: found, required: text(UIText(required))) }
        case .loginRequired: UIText(.commonLoginRequired)
        case .sessionExpired: UIText(.commonSessionExpired)
        case .insufficientPermission: UIText(.commonInsufficientPermission)
        case .offline: UIText(.commonOffline)
        case .unavailable: UIText(.commonUnavailable)
        case .error: UIText(.commonError)
        case .ready: UIText(.commonReady)
        }
    }

    var symbol: String {
        switch self {
        case .ready: "checkmark.circle.fill"
        case .checking: "arrow.triangle.2.circlepath"
        case .offline: "wifi.slash"
        case .disconnected: "minus.circle"
        case .loginRequired, .sessionExpired: "person.crop.circle.badge.exclamationmark"
        case .insufficientPermission: "lock.fill"
        case .toolMissing, .incompatibleVersion: "wrench.and.screwdriver"
        case .unavailable: "nosign"
        case .error: "exclamationmark.triangle.fill"
        }
    }

    var tone: Tone {
        switch self {
        case .ready: .good
        case .checking: .busy
        case .offline, .loginRequired, .sessionExpired, .incompatibleVersion, .toolMissing, .insufficientPermission: .warning
        case .error: .error
        case .disconnected, .unavailable: .neutral
        }
    }

    /// Próxima ação possível, em texto.
    var guidance: AppText? {
        switch self {
        case .disconnected: AppText("common.useConnectToTurnOnSync", "Use Conectar para ativar a sincronização no My Workstation.")
        case .checking: nil
        case .toolMissing(let tool):
            AppText("common.installToolThroughItsOfficialChannel", "Instale \(tool) pelo canal oficial ou indique o caminho do executável em Configurações, nos detalhes do conector. O app abre pelo Finder sem o PATH do terminal.", tool)
        case .incompatibleVersion: AppText("common.updateTheToolThroughItsOfficial", "Atualize a ferramenta pelo canal oficial e teste a conexão novamente.")
        case .loginRequired: AppText("common.useConnectToOpenTheOfficial", "Use Conectar para abrir o login oficial.")
        case .sessionExpired: AppText("common.useReconnectToRenewTheSession", "Use Reconectar para renovar a sessão pelo login oficial.")
        case .insufficientPermission(let detail): detail
        case .offline(let last?):
            AppText("common.offlineCachedFrom",
                    "Sem conexão. Dados em cache de \(last.formatted(.relative(presentation: .named).locale(Locale(identifier: "pt_BR")))).", AppText.Argument.relative(last))
        case .offline(nil): AppText("common.noConnectionToTheService", "Sem conexão com o serviço.")
        case .unavailable(let reason): reason
        case .error(let error): error.shownText
        case .ready: nil
        }
    }
}

extension ConnectorAction {
    var label: UIText {
        switch self {
        case .connect: UIText(.commonConnect)
        case .testConnection: UIText(.commonTestConnection)
        case .reconnect: UIText(.commonReconnect)
        case .disconnect: UIText(.commonDisconnect)
        }
    }
}

extension Capability {
    var label: UIText {
        switch self {
        case .agentRuntime: UIText(.commonAgentSessions)
        case .workItems: UIText(.commonWorkItems)
        case .repositories: UIText(.commonRepositories)
        case .pullRequests: UIText(.commonPullRequests)
        case .automations: UIText(.commonPipelinesAndAutomations)
        case .messaging: UIText(.commonMessages)
        case .notifications: UIText(.commonInboxNotifications)
        default: .verbatim(rawValue)
        }
    }
}

extension ContextItem.Kind {
    var symbol: String {
        switch self {
        case .workItem: "rectangle.split.3x1"
        case .issue: "smallcircle.filled.circle"
        case .repository: "point.topleft.down.to.point.bottomright.curvepath"
        case .pullRequest: "arrow.triangle.pull"
        case .pipeline: "play"
        case .thread: "person.2"
        case .file: "doc"
        case .note: "note.text"
        case .quote: "text.quote"
        }
    }
    var label: UIText {
        switch self {
        case .workItem: UIText(.commonWorkItem)
        case .issue: UIText(.commonIssue)
        case .repository: UIText(.commonRepository)
        case .pullRequest: UIText(.commonPullRequest)
        case .pipeline: UIText(.commonPipeline)
        case .thread: UIText(.commonConversation)
        case .file: UIText(.commonFile)
        case .note: UIText(.commonNote)
        case .quote: UIText(.commonQuote)
        }
    }
}

enum EffortLabel {
    static func text(_ value: String) -> UIText {
        switch value {
        case "minimal": UIText(.commonMinimal)
        case "low": UIText(.commonLow)
        case "medium": UIText(.commonMedium)
        case "high": UIText(.commonHigh)
        case "xhigh": UIText(.commonExtraHigh)
        case "max": UIText(.commonMaximum)
        case "none": UIText(.commonNone)
        case "default": UIText(.commonDefault)
        case "thinking": UIText(.commonOn)
        default: .verbatim(value.capitalized)
        }
    }
}

enum SpeedLabel {
    static func text(_ value: String) -> UIText {
        switch value {
        case "standard": UIText(.commonSpeedStandard)
        case "fast": UIText(.commonFast)
        case "flex": UIText(.commonFlex)
        default: .verbatim(value.capitalized)
        }
    }
}
