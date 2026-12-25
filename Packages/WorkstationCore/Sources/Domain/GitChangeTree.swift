public struct GitChangeTree: Sendable, Identifiable {
    public let id: String
    public let name: String
    public let change: GitChange?
    public let children: [GitChangeTree]?

    public var changes: [GitChange] {
        if let change { return [change] }
        return children?.flatMap(\.changes) ?? []
    }

    public static func nodes(for changes: [GitChange]) -> [GitChangeTree] {
        nodes(for: changes, prefix: "")
    }

    private static func nodes(for changes: [GitChange], prefix: String) -> [GitChangeTree] {
        var files: [GitChangeTree] = []
        var directories: [String: [GitChange]] = [:]
        for change in changes {
            let suffix = change.path.dropFirst(prefix.count)
            if let slash = suffix.firstIndex(of: "/") {
                directories[String(suffix[..<slash]), default: []].append(change)
            } else {
                files.append(GitChangeTree(id: change.path, name: String(suffix), change: change, children: nil))
            }
        }
        let folders = directories.keys.sorted().map { name in
            let path = prefix + name + "/"
            return GitChangeTree(id: path, name: name, change: nil,
                                 children: nodes(for: directories[name, default: []], prefix: path))
        }
        return folders + files.sorted { $0.name < $1.name }
    }
}
