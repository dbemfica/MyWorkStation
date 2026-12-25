import Foundation

public enum GitChangeGroup: String, CaseIterable, Hashable, Sendable {
    case conflict, staged, pending
}

public struct GitChange: Hashable, Sendable, Identifiable {
    public let path: String
    public let originalPath: String?
    public let group: GitChangeGroup
    public let code: Character

    public struct ID: Hashable, Sendable {
        let path: String
        let group: GitChangeGroup
    }

    public var id: ID { ID(path: path, group: group) }

    public init(path: String, originalPath: String? = nil, group: GitChangeGroup, code: Character) {
        self.path = path
        self.originalPath = originalPath
        self.group = group
        self.code = code
    }
}

public struct GitStatus: Hashable, Sendable {
    public let branch: String
    public let upstream: String?
    public let ahead: Int
    public let behind: Int
    public let changes: [GitChange]
    public var changedPathCount: Int { Set(changes.map(\.path)).count }

    public init(branch: String, changes: [GitChange], upstream: String? = nil,
                ahead: Int = 0, behind: Int = 0) {
        self.branch = branch
        self.upstream = upstream
        self.ahead = ahead
        self.behind = behind
        self.changes = changes
    }
}

extension GitStatus {
    public func reviewChanges(in group: GitChangeGroup, matching filter: String) -> [GitChange] {
        let query = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        return changes.filter {
            $0.group == group && (query.isEmpty || $0.path.localizedCaseInsensitiveContains(query) ||
                $0.originalPath?.localizedCaseInsensitiveContains(query) == true)
        }
    }

    public func reviewSelection(after previous: GitChange) -> GitChange? {
        changes.first { $0.id == previous.id } ??
            changes.first { $0.path == previous.path && $0.group != .conflict && previous.group != .conflict }
    }

    public func canCommit(message: String) -> Bool {
        !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            changes.contains { $0.group == .staged }
    }
}
