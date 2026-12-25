import Domain

/// Textos da terceira linha do card: a primeira referência citada e quantas outras existem.
struct SessionReferenceLine: Equatable {
    let text: String
    let counter: String?
    let iconAsset: String?
    /// Texto lido pelo leitor de tela.
    let spoken: String

    init(_ references: [SessionReference]) {
        guard let first = references.first else {
            text = "Sem referência"
            spoken = text
            counter = nil
            iconAsset = nil
            return
        }
        let isGitHub = first.source == RepositoryReference.gitHub
        let others = references.count - 1
        text = [first.label, first.title].compactMap { $0 }.joined(separator: " ")
        counter = others > 0 ? "+\(others)" : nil
        iconAsset = isGitHub ? "GitHubMark" : "AzureDevOpsMark"
        spoken = "\(isGitHub ? "GitHub" : "Azure DevOps") \(text)" + (others > 0 ? " e mais \(others)" : "")
    }
}
