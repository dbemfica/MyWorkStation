import Domain

/// Menu `#` com o GitHub e o Azure DevOps numa lista só. Uma fonte com problema não esconde a outra.
public struct CombinedReferenceMenu: Hashable, Sendable {
    public var items: [RepositoryReference]
    public var status: ReferencesController.Status?
    public var canShowClosed: Bool
    /// Repositório do GitHub; `nil` quando a lista não inclui o GitHub.
    public var gitHub: ReferenceTarget?
    public var hasAzure: Bool

    public init?(gitHub: ReferencesController.Menu?, azure: ReferencesController.Menu?, query: ReferenceQuery) {
        // Com o Azure na lista, não é preciso pedir a conexão do GitHub.
        let gitHub = azure != nil && gitHub?.status == .disconnected ? nil : gitHub
        let menus = [gitHub, azure].compactMap { $0 }
        guard let first = menus.first else { return nil }
        self.gitHub = gitHub?.target
        hasAzure = azure != nil
        canShowClosed = menus.contains { $0.canShowClosed }
        guard let gitHub, let azure else {
            items = first.items
            status = first.status
            return
        }
        // Cada fonte já limitou a própria lista: aqui só a ordem muda.
        items = ReferenceSearch.results(gitHub.items + azure.items, query: query, limit: .max)
        let failures = [("GitHub", gitHub.status), ("Azure DevOps", azure.status)].compactMap { name, status in
            if case .failed(let message)? = status { AppText.joined([.verbatim(name + ":"), message]) } else { nil }
        }
        status = if !failures.isEmpty { .failed(.joined(failures, separator: "\n")) }
            else if menus.contains(where: { $0.status == .loading }) { .loading }
            else if items.isEmpty { .empty }
            else { nil }
    }
}
