public struct GitHistoryFile: Hashable, Sendable, Identifiable {
    public let path: String
    public let previousPath: String?
    public let status: String
    public var id: String { path }

    public init(path: String, previousPath: String? = nil, status: String) {
        self.path = path
        self.previousPath = previousPath
        self.status = status
    }
}
