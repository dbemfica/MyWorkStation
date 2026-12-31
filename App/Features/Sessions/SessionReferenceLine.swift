import Domain

/// Textos da terceira linha do card: a primeira referência citada e quantas outras existem.
struct SessionReferenceLine: Equatable {
    let text: UIText
    let counter: String?
    let iconAsset: String?
    /// Texto lido pelo leitor de tela.
    let spoken: UIText

    init(_ references: [SessionReference]) {
        guard let first = references.first else {
            text = UIText(.sessionNoReference)
            spoken = text
            counter = nil
            iconAsset = nil
            return
        }
        let isGitHub = first.source == RepositoryReference.gitHub
        let others = references.count - 1
        text = .joined([.verbatim(first.label), first.title.map { .verbatim($0) }], separator: " ")
        counter = others > 0 ? "+\(others)" : nil
        iconAsset = isGitHub ? "GitHubMark" : "AzureDevOpsMark"
        let full = UIText.joined([.verbatim(isGitHub ? "GitHub" : "Azure DevOps"), text], separator: " ")
        spoken = others > 0 ? UIText { text in .sessionReferenceMore(reference: text(full), count: "\(others)") } : full
    }
}
