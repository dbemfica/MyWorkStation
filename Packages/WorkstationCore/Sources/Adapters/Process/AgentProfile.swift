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

    /// Variáveis herdadas que mandariam parte dos dados para outra pasta.
    private static let redirects = ["CLAUDE_SECURESTORAGE_CONFIG_DIR", "CODEX_SQLITE_HOME"]

    /// Ambiente final do processo. Sem perfil, o herdado fica como está.
    static func apply(_ profile: [String: String], to environment: [String: String]) -> [String: String] {
        guard !profile.isEmpty else { return environment }
        return environment.filter { !redirects.contains($0.key) }.merging(profile) { $1 }
    }

    /// Comando para o Terminal na pasta da conta.
    static func command(_ command: [String], _ profile: [String: String]) -> [String] {
        profile.isEmpty ? command : ["/usr/bin/env"] + profile.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" } + command
    }

    /// Pasta do perfil padrão: a da variável herdada ou a da pasta do usuário.
    static func defaultFolder(_ variable: String, _ name: String) -> String {
        ProcessInfo.processInfo.environment[variable].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory() + "/" + name
    }
}

/// Executor que acrescenta as variáveis da conta a todo comando.
struct ProfileRunner: CommandRunning {
    private let base: any CommandRunning
    private let profile: [String: String]

    init(base: any CommandRunning, profile: [String: String]) {
        self.profile = profile
        // As variáveis de um comando só se somam às herdadas: o que levaria a outra pasta precisa sair daqui.
        if var process = base as? ProcessRunner {
            process.environment = AgentProfile.apply(profile, to: process.environment)
            self.base = process
        } else {
            self.base = base
        }
    }

    func run(_ executable: String, _ arguments: [String], workingDirectory: String?, timeout: Double) async throws -> CommandResult {
        try await base.run(executable, arguments, workingDirectory: workingDirectory, timeout: timeout, environment: profile)
    }

    func run(_ executable: String, _ arguments: [String], workingDirectory: String?, timeout: Double,
             environment: [String: String]) async throws -> CommandResult {
        try await base.run(executable, arguments, workingDirectory: workingDirectory, timeout: timeout, environment: environment.merging(profile) { $1 })
    }
}
