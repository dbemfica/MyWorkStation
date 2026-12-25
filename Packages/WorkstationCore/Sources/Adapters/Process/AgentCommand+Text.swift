import Application

extension AgentCommand {
    /// Texto do comando nativo (`/compact`, `/goal …`), que as CLIs interpretam como no terminal.
    var slashText: String {
        switch self {
        case .compact: "/compact"
        case .goal(.set(let objective)): "/goal \(objective)"
        case .goal(.clear): "/goal clear"
        case .goal(.pause): "/goal pause"
        case .goal(.resume): "/goal resume"
        case .goal(.show): "/goal"
        }
    }
}
