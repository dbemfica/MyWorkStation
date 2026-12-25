import Foundation
import os
import Domain
import Adapters

/// Projeto fictício com uma worktree dentro dele: 1 arquivo alterado na raiz e 2 na worktree. Nada é lido do disco.
final class WorktreeGit: CommandRunning, Sendable {
    static let root = "/Exemplo/Portal"
    static let worktree = "/Exemplo/Portal/.worktrees/login"

    private let missing: OSAllocatedUnfairLock<Set<String>>

    /// `missing`: pastas que o Git não consegue ler.
    init(missing: Set<String> = []) { self.missing = OSAllocatedUnfairLock(initialState: missing) }

    var port: LocalGit { LocalGit(runner: self) }

    func run(_ executable: String, _ arguments: [String], workingDirectory: String?, timeout: Double) async throws -> CommandResult {
        let folder = workingDirectory ?? ""
        let isWorktree = folder.hasPrefix(Self.worktree)
        guard folder.hasPrefix(Self.root), !missing.withLock({ $0.contains(folder) }) else {
            return CommandResult(exitCode: 128, stdout: "", stderr: "fatal: not a git repository")
        }
        func reply(_ text: String) -> CommandResult { CommandResult(exitCode: 0, stdout: text, stderr: "") }
        if arguments.contains("worktree") {
            return reply("worktree \(Self.root)\0HEAD a\0branch refs/heads/main\0\0worktree \(Self.worktree)\0HEAD b\0branch refs/heads/login\0\0")
        }
        if arguments.contains("rev-parse") { return reply((isWorktree ? Self.worktree : Self.root) + "\n") }
        if arguments.contains("status") {
            let files = isWorktree ? ["Login.swift", "Tela.swift"] : ["README.md"]
            return reply("# branch.head \(isWorktree ? "login" : "main")\0" + files.map { "1 .M N... 100644 100644 100644 a b \($0)\0" }.joined())
        }
        return reply("")
    }

    /// Sessão na pasta do projeto cujo agente editou os caminhos dados.
    static func session(_ title: String = "Tarefa", edited: [String] = [], folder: String? = root) -> AgentSession {
        var session = AgentSession(title: title, project: "Portal", workingDirectory: folder,
                                   selection: AgentSelection(providerID: ConnectorID("simulated-agent"), modelID: "sintetico"))
        session.activities = edited.map { ActivityItem(id: $0, kind: .fileChange, title: "a", input: $0, state: .completed) }
        return session
    }
}
