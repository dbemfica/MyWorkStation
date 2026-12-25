import SwiftUI
import Domain
import Application

extension SessionStatus {
    var label: String {
        switch self {
        case .available: "Disponível"
        case .running: "Em execução"
        case .awaitingAction: "Aguardando ação"
        case .paused: "Pausado"
        case .completed: "Concluído"
        case .failed: "Falha"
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
    var label: String {
        switch self {
        case .disconnected: "Desconectado"
        case .checking: "Verificando…"
        case .toolMissing(let tool): "\(tool) não encontrado"
        case .incompatibleVersion(let found, let required): "Versão incompatível (\(found); requer \(required))"
        case .loginRequired: "Login necessário"
        case .sessionExpired: "Sessão expirada"
        case .insufficientPermission: "Permissão insuficiente"
        case .offline: "Offline"
        case .unavailable: "Indisponível"
        case .error: "Erro"
        case .ready: "Pronto"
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
    var guidance: String? {
        switch self {
        case .disconnected: "Use Conectar para ativar a sincronização no My Workstation."
        case .checking: nil
        case .toolMissing(let tool): "Instale \(tool) pelo canal oficial ou indique o caminho do executável em Configurações, nos detalhes do conector. O app abre pelo Finder sem o PATH do terminal."
        case .incompatibleVersion: "Atualize a ferramenta pelo canal oficial e teste a conexão novamente."
        case .loginRequired: "Use Conectar para abrir o login oficial."
        case .sessionExpired: "Use Reconectar para renovar a sessão pelo login oficial."
        case .insufficientPermission(let detail): detail
        case .offline(let lastSync):
            lastSync.map { "Sem conexão. Dados em cache de \($0.formatted(.relative(presentation: .named)))." } ?? "Sem conexão com o serviço."
        case .unavailable(let reason): reason
        case .error(let error): [error.message, error.recovery].compactMap { $0 }.joined(separator: " ")
        case .ready: nil
        }
    }
}

extension ConnectorAction {
    var label: String {
        switch self {
        case .connect: "Conectar"
        case .testConnection: "Testar conexão"
        case .reconnect: "Reconectar"
        case .disconnect: "Desconectar"
        }
    }
}

extension Capability {
    var label: String {
        switch self {
        case .agentRuntime: "Sessões de agente"
        case .workItems: "Itens de trabalho"
        case .repositories: "Repositórios"
        case .pullRequests: "Pull requests"
        case .automations: "Pipelines e automações"
        case .messaging: "Mensagens"
        case .notifications: "Notificações na Entrada"
        default: rawValue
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
    var label: String {
        switch self {
        case .workItem: "Item de trabalho"
        case .issue: "Issue"
        case .repository: "Repositório"
        case .pullRequest: "Pull request"
        case .pipeline: "Pipeline"
        case .thread: "Conversa"
        case .file: "Arquivo"
        case .note: "Nota"
        case .quote: "Citação"
        }
    }
}

enum EffortLabel {
    static func text(_ value: String) -> String {
        switch value {
        case "minimal": "Mínimo"
        case "low": "Baixo"
        case "medium": "Médio"
        case "high": "Alto"
        case "xhigh": "Muito alto"
        case "max": "Máximo"
        case "none": "Nenhum"
        case "default": "Padrão"
        case "thinking": "Ativado"
        default: value.capitalized
        }
    }
}

enum SpeedLabel {
    static func text(_ value: String) -> String {
        switch value {
        case "standard": "Padrão"
        case "fast": "Rápida"
        case "flex": "Flexível"
        default: value.capitalized
        }
    }
}
