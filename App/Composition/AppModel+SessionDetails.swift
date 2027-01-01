import Foundation
import Observation
import Domain
import Application

/// Detalhes da sessão e o caminho dela até a tela do Git.
extension AppModel {
    func showDetails(of id: SessionID) { workspaceSheet = .details(id) }

    func canOpenGit(_ session: AgentSession) -> Bool { gitFolder(of: session) != nil }

    /// Abre a tela do Git no projeto da sessão, com a pasta em que ela trabalha. A sessão selecionada continua a mesma.
    func openGit(for id: SessionID) async {
        guard let session = sessions.session(id), let folder = gitFolder(of: session) else { return }
        workspaceSheet = nil
        connectors.navigate(to: .git)
        await git.reveal(in: folder.project, base: folder.base, edited: SessionDetails.editedPaths(in: session))
    }

    /// Repositório ou worktree da sessão; `nil` sem pasta ou fora de um repositório.
    func locateGit(of id: SessionID) async throws -> GitLocation? {
        guard let session = sessions.session(id), let folder = gitFolder(of: session) else { return nil }
        return try await git.locate(in: folder.project, base: folder.base, edited: SessionDetails.editedPaths(in: session))
    }

    /// Na worktree criada pelo app, o projeto é o repositório de origem: assim os dois aparecem no menu do Git.
    private func gitFolder(of session: AgentSession) -> (project: String, base: String)? {
        if let worktree = session.worktree { return (worktree.repositoryRoot, worktree.path) }
        return session.workingDirectory.map { ($0, $0) }
    }

    /// Organização conectada, para os cards citados só pelo número.
    var azureOrganization: URL? { connectors.states[Self.azureID]?.details?.organization.flatMap { URL(string: $0) } }
}

/// O que a tela de detalhes mostra além do resumo da sessão. É calculado ao abrir, nunca no `body`.
@MainActor
@Observable
final class SessionDetailsLoader {
    enum Git: Equatable {
        case loading, noFolder, noRepository
        case ready(GitLocation)
        case failed(AppText)
    }

    struct Changes: Equatable {
        var files: Int
        var additions: Int
        var deletions: Int
    }

    private(set) var details: SessionDetails?
    private(set) var git = Git.loading
    /// Tudo o que mudou desde o primeiro turno, inclusive o que já foi commitado.
    private(set) var changes: Changes?

    func load(_ id: SessionID, from model: AppModel) async {
        guard let session = model.sessions.currentSession(id) else { return }
        let details = await Self.summary(session)
        guard !Task.isCancelled else { return }
        self.details = details

        let git: Git
        do {
            if !model.canOpenGit(session) { git = .noFolder }
            else if let location = try await model.locateGit(of: id) { git = .ready(location) }
            else { git = .noRepository }
        } catch { git = .failed(WorkspaceErrorText.describe(error)) }
        guard !Task.isCancelled else { return }
        self.git = git

        // Sem ponto de restauração não há total da sessão; a linha só não aparece.
        let files = (try? await model.workspace.changes(id, .session)) ?? []
        guard !Task.isCancelled else { return }
        changes = files.isEmpty ? nil : Changes(files: files.count, additions: files.reduce(0) { $0 + $1.additions },
                                                deletions: files.reduce(0) { $0 + $1.deletions })
    }

    @concurrent private nonisolated static func summary(_ session: AgentSession) async -> SessionDetails { SessionDetails(session) }
}
