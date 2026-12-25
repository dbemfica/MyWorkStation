public struct GitStash: Hashable, Sendable, Identifiable {
    public let id: String
    public let commit: String
    public let message: String

    public init(id: String, commit: String, message: String) {
        self.id = id
        self.commit = commit
        self.message = message
    }
}

public enum GitStashAction: Sendable {
    case save(String, includeUntracked: Bool)
    case apply(GitStash, remove: Bool)
    case drop(GitStash)
}
