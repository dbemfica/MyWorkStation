public struct GitCommit: Hashable, Sendable, Identifiable {
    public let id: String
    public let parents: [String]
    public let references: String
    public let subject: String

    public init(id: String, parents: [String], references: String, subject: String) {
        self.id = id
        self.parents = parents
        self.references = references
        self.subject = subject
    }
}

/// Nome que aponta para um commit, mostrado no grafo.
public struct GitCommitLabel: Hashable, Sendable {
    public enum Kind: Hashable, Sendable { case head, branch, remote, tag }
    public let name: String
    public let kind: Kind

    public init(name: String, kind: Kind) {
        self.name = name
        self.kind = kind
    }
}

extension GitCommit {
    public var isMerge: Bool { parents.count > 1 }
    public var shortID: String { String(id.prefix(7)) }

    /// Etiquetas lidas dos nomes completos de `--decorate=full`. Referências internas ficam de fora.
    public var labels: [GitCommitLabel] {
        references.split(separator: ", ").flatMap { entry -> [GitCommitLabel] in
            var name = entry
            var labels: [GitCommitLabel] = []
            if name.hasPrefix("HEAD -> ") {
                labels.append(GitCommitLabel(name: "HEAD", kind: .head))
                name = name.dropFirst(8)
            } else if name == "HEAD" {
                return [GitCommitLabel(name: "HEAD", kind: .head)]
            }
            if name.hasPrefix("tag: ") { name = name.dropFirst(5) }
            let kinds: [(String, GitCommitLabel.Kind)] = [("refs/heads/", .branch), ("refs/remotes/", .remote), ("refs/tags/", .tag)]
            // `origin/HEAD` só repete outra referência.
            guard let (prefix, kind) = kinds.first(where: { name.hasPrefix($0.0) }), !(kind == .remote && name.hasSuffix("/HEAD")) else { return labels }
            return labels + [GitCommitLabel(name: String(name.dropFirst(prefix.count)), kind: kind)]
        }
    }
}

/// O que a página do commit mostra além do que já vem no grafo.
public struct GitCommitDetails: Hashable, Sendable {
    /// Mensagem sem a primeira linha.
    public let body: String
    public let files: [GitHistoryFile]
    /// Totais por caminho; binários não têm.
    public let totals: [String: GitLineTotals]
    public let sum: GitLineTotals

    public init(body: String, files: [GitHistoryFile], totals: [String: GitLineTotals]) {
        self.body = body
        self.files = files
        self.totals = totals
        sum = GitLineTotals(added: totals.values.reduce(0) { $0 + $1.added }, removed: totals.values.reduce(0) { $0 + $1.removed })
    }
}
