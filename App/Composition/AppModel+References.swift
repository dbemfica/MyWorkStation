import Foundation
import Domain
import Application

/// Menu `#` do compositor: issues e PRs do GitHub, cards e PRs do Azure DevOps.
extension AppModel {
    static let azureID = ConnectorID("azure-devops")

    /// Procura no repositório da pasta da sessão ou, na falta dele, no aberto na área do GitHub.
    static func makeReferences(composition: AppComposition, connectors: ConnectorsController, workspace: SessionWorkspaceController,
                               gitHub: RepositoryWorkController) -> ReferencesController {
        ReferencesController(
            target: { [weak workspace, weak gitHub] directory in
                if let directory, let remote = await workspace?.remoteRepository(at: directory), remote.kind == .github {
                    return ReferenceTarget(repository: remote.scope, isSessionRepository: true)
                }
                return gitHub?.repository.map { ReferenceTarget(repository: $0, isSessionRepository: false) }
            },
            port: { [weak connectors] in
                guard let connectors, isConnected(gitHubID, connectors) else { return nil }
                return composition.port(gitHubID, (any RepositoryReferencesPort).self)
            },
            describe: WorkErrorText.describe)
    }

    /// Procura em todos os projetos da organização, seja qual for a pasta. Sem conexão, não há o que mostrar.
    static func makeAzureReferences(composition: AppComposition, connectors: ConnectorsController) -> ReferencesController {
        ReferencesController(
            target: { [weak connectors] _ in
                guard let connectors, isConnected(azureID, connectors) else { return nil }
                return ReferenceTarget(repository: "", isSessionRepository: false)
            },
            port: { composition.port(azureID, (any RepositoryReferencesPort).self) },
            describe: WorkErrorText.describe)
    }

    var isGitHubConnected: Bool { Self.isConnected(Self.gitHubID, connectors) }
    var isAzureConnected: Bool { Self.isConnected(Self.azureID, connectors) }

    private static func isConnected(_ id: ConnectorID, _ connectors: ConnectorsController) -> Bool {
        connectors.isEnabled(id) && connectors.states[id]?.isEstablished == true
    }

    /// Itens de outra conta, organização ou projeto não ficam na memória.
    func azureStateChanged(_ state: ConnectionState) {
        switch state {
        case .ready(let details):
            azureReferences.use(account: [details.account, details.organization, details.project].map { $0 ?? "" }.joined(separator: "\n"))
        case .offline, .checking: return
        default: azureReferences.use(account: nil)
        }
    }

    func referenceMenu(for id: SessionID, query: String) -> CombinedReferenceMenu? {
        CombinedReferenceMenu(gitHub: references.menu(for: id), azure: azureReferences.menu(for: id), query: ReferenceQuery(query))
    }

    func showReferences(_ query: String, in directory: String?, for id: SessionID) {
        references.show(query, in: directory, for: id)
        azureReferences.show(query, in: directory, for: id)
    }

    func showClosedReferences(for id: SessionID) {
        references.showClosed(for: id)
        azureReferences.showClosed(for: id)
    }

    func closeReferences(for id: SessionID) {
        references.close(for: id)
        azureReferences.close(for: id)
    }

    /// Acompanha a citação no texto com título, repositório ou projeto e link.
    func addReference(_ item: RepositoryReference, to id: SessionID) {
        let kind: ContextItem.Kind = switch item.kind {
        case .issue: .issue
        case .pullRequest: .pullRequest
        case .workItem: .workItem
        }
        sessions.pickReference(id, ContextItem(kind: kind, source: item.source, title: "#\(item.number) \(item.title)",
                                            externalID: item.url?.absoluteString ?? item.id, scope: item.repository))
    }
}
