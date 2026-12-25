public struct GitWorktree: Sendable, Identifiable {
    public let path: String
    public let branch: String?
    public var id: String { path }

    public init(path: String, branch: String?) {
        self.path = path
        self.branch = branch
    }
}
