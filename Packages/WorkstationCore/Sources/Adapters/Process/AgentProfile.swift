import Foundation
import Domain

/// Variáveis que prendem a CLI de um agente à pasta de uma conta. O perfil padrão roda sem nenhuma delas: no Claude,
/// por exemplo, apontar de forma explícita para a pasta padrão já troca a entrada do Keychain e perde o login.
enum AgentProfile {
    static func environment(_ provider: ConnectorID, folder: String?) -> [String: String] {
        guard let folder else { return [:] }
        return switch provider.rawValue {
        case "claude-code": ["CLAUDE_CONFIG_DIR": folder]
        case "codex": ["CODEX_HOME": folder]
        case "github-copilot": ["COPILOT_HOME": folder]
        // Só dados e estado: as regras de permissão do usuário continuam em `~/.config/opencode`.
        case "opencode": ["XDG_DATA_HOME": folder + "/data", "XDG_STATE_HOME": folder + "/state"]
        default: [:]
        }
    }
}
