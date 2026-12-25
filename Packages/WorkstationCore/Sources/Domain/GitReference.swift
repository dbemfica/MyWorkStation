import Foundation

public struct GitReference: Hashable, Sendable, Identifiable {
    public enum Kind: Hashable, Sendable { case branch, remote, tag }
    public let name: String
    public let kind: Kind
    /// Data do último commit, ou da criação no caso de uma tag anotada.
    public let date: Date?
    public var id: String {
        switch kind {
        case .branch: "refs/heads/" + name
        case .remote: "refs/remotes/" + name
        case .tag: "refs/tags/" + name
        }
    }

    /// Nome da branch local: numa remota, sem o nome do remoto.
    public var localName: String {
        guard kind == .remote, let slash = name.firstIndex(of: "/") else { return name }
        return String(name[name.index(after: slash)...])
    }

    public init(name: String, kind: Kind, date: Date? = nil) {
        self.name = name
        self.kind = kind
        self.date = date
    }
}

public enum GitReferenceAction: Sendable {
    case createBranch(String)
    case createAndSwitch(String)
    case switchBranch(String)
    /// Cria a branch local que acompanha uma remota e troca para ela.
    case track(GitReference)
    case renameBranch(String, to: String)
    case deleteBranch(String)
    case createTag(String)
    case checkoutTag(String)
    case merge(GitReference)
    /// Merge que sempre cria um commit, mesmo quando bastaria avançar a branch.
    case mergeCommit(GitReference)
    case rebase(GitReference)
    case cherryPick(GitCommit)
}
