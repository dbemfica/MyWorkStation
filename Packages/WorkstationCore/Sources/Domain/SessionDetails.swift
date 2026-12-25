import Foundation

/// Resumo de uma sessão para a tela de detalhes. Percorre a conversa inteira: monte fora da thread principal.
public struct SessionDetails: Hashable, Sendable {
    public let userMessages: Int
    public let agentMessages: Int
    public let commands: Int
    public let updatedAt: Date
    public let lastTurnDuration: TimeInterval?
    public let usage: TokenUsage
    public let contextUsage: TokenUsage?
    public let userReferences: [SessionReference]
    /// Itens que só o agente citou.
    public let agentReferences: [SessionReference]

    public init(_ session: AgentSession) {
        userMessages = session.messages.count { $0.role == .user }
        agentMessages = session.messages.count { $0.role == .agent }
        commands = session.activities.count { $0.kind == .command }
        updatedAt = session.updatedAt
        lastTurnDuration = session.lastTurnDuration
        usage = session.totalUsage
        contextUsage = session.contextUsage
        userReferences = SessionReferences.mentioned(in: session)
        agentReferences = SessionReferences.mentionedByAgent(in: session)
    }

    /// Caminhos completos dos arquivos que o agente alterou, da ação mais recente para a mais antiga.
    public static func editedPaths(in session: AgentSession) -> [String] {
        let folder = session.runtimeInfo?.workingDirectory ?? session.workingDirectory
        var seen: Set<String> = []
        return session.activities.reversed().lazy
            .filter { $0.kind == .fileChange && $0.state != .failed && $0.state != .declined }
            .flatMap { ($0.input ?? "").split(separator: "\n").map(String.init) }
            .compactMap { path in
                if path.hasPrefix("/") { return path }
                return folder.map { URL(fileURLWithPath: $0).appendingPathComponent(path).standardizedFileURL.path }
            }
            .filter { seen.insert($0).inserted }
    }
}

/// Escolhe em qual repositório ou worktree está o trabalho da sessão.
public enum SessionGitFolder {
    /// Vale a pasta do arquivo editado por último. Sem edição em nenhuma, a que contém `base` e, por fim, a primeira.
    public static func choose(from folders: [String], edited: [String], base: String) -> String? {
        for path in edited + [base] {
            // Uma worktree pode ficar dentro do próprio repositório: a pasta mais específica ganha.
            if let folder = folders.filter({ contains($0, path) }).max(by: { $0.count < $1.count }) { return folder }
        }
        return folders.first
    }

    private static func contains(_ folder: String, _ path: String) -> Bool { path == folder || path.hasPrefix(folder + "/") }
}
