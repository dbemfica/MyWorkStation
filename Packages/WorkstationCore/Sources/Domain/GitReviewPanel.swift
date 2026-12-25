import Foundation

/// Linhas acrescentadas e removidas de um arquivo.
public struct GitLineTotals: Hashable, Sendable {
    public let added: Int
    public let removed: Int

    public init(added: Int, removed: Int) {
        self.added = added
        self.removed = removed
    }
}

/// Commit em que a branch está.
public struct GitHead: Hashable, Sendable {
    public let id: String
    public let message: String
    public var shortID: String { String(id.prefix(7)) }

    public init(id: String, message: String) {
        self.id = id
        self.message = message
    }
}

public enum GitLineEnding: String, Sendable { case lf, crlf, mixed }

public enum GitChangeFilter: Hashable, CaseIterable, Sendable {
    case all, conflict, staged, pending

    public var groups: [GitChangeGroup] {
        switch self {
        case .all: GitChangeGroup.allCases
        case .conflict: [.conflict]
        case .staged: [.staged]
        case .pending: [.pending]
        }
    }

    public func count(in status: GitStatus) -> Int { status.changes.count { groups.contains($0.group) } }

    /// Filtros oferecidos: o de conflitos só existe enquanto há algum.
    public static func available(in status: GitStatus) -> [GitChangeFilter] {
        allCases.filter { $0 != .conflict || $0.count(in: status) > 0 }
    }
}

public struct GitCommitMessage: Sendable {
    public static let subjectLimit = 72
    public let subjectLength: Int
    public var isSubjectTooLong: Bool { subjectLength > Self.subjectLimit }

    public init(_ text: String) { subjectLength = text.prefix { !$0.isNewline }.count }
}

/// O que falta para o commit acontecer.
public enum GitCommitStep: Equatable, Sendable {
    case conflicts(Int)
    case nothingToCommit
    case missingMessage
    /// Nada preparado: o app pergunta se deve preparar tudo.
    case prepareAll([GitChange])
    case ready
}

extension GitStatus {
    public func commitStep(message: String, amending: Bool) -> GitCommitStep {
        let conflicts = changes.count { $0.group == .conflict }
        if conflicts > 0 { return .conflicts(conflicts) }
        if amending { return .ready }
        if changes.isEmpty { return .nothingToCommit }
        if message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .missingMessage }
        return changes.contains { $0.group == .staged } ? .ready : .prepareAll(changes)
    }
}

extension GitChange {
    /// Letra mostrada na lista: não rastreado é U, como no VS Code, e conflito é C.
    public var letter: String {
        if group == .conflict { return "C" }
        return code == "?" ? "U" : String(code)
    }

    public var name: String { path.split(separator: "/").last.map(String.init) ?? path }

    public var folder: String {
        path.lastIndex(of: "/").map { String(path[..<$0]) } ?? ""
    }
}

extension GitChangeTree {
    /// Linha da árvore já na ordem de exibição.
    public struct Row: Identifiable, Sendable {
        public let id: String
        public let name: String
        public let depth: Int
        public let change: GitChange?
        public let changes: [GitChange]
    }

    public static func rows(for changes: [GitChange], collapsed: Set<String>) -> [Row] {
        var rows: [Row] = []
        append(nodes(for: changes), depth: 0, collapsed: collapsed, to: &rows)
        return rows
    }

    private static func append(_ nodes: [GitChangeTree], depth: Int, collapsed: Set<String>, to rows: inout [Row]) {
        for node in nodes {
            var node = node
            var name = node.name
            while let children = node.children, children.count == 1, children[0].change == nil {
                node = children[0]
                name += "/" + node.name
            }
            rows.append(Row(id: node.id, name: name, depth: depth, change: node.change, changes: node.changes))
            if let children = node.children, !collapsed.contains(node.id) {
                append(children, depth: depth + 1, collapsed: collapsed, to: &rows)
            }
        }
    }
}

/// Resultado da busca no seletor de branches.
public struct GitReferenceSearch: Sendable {
    public let branches: [GitReference]
    public let remotes: [GitReference]
    public let tags: [GitReference]
    /// Nome que a busca pode criar; `nil` quando vazio ou já existente.
    public let newBranch: String?
    public var isEmpty: Bool { branches.isEmpty && remotes.isEmpty && tags.isEmpty && newBranch == nil }

    public init(_ references: [GitReference], query: String) {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let found = references.filter { text.isEmpty || $0.name.localizedCaseInsensitiveContains(text) }
        branches = found.filter { $0.kind == .branch }
        remotes = found.filter { $0.kind == .remote }
        tags = found.filter { $0.kind == .tag }
        let name = text.split(whereSeparator: \.isWhitespace).joined(separator: "-")
        let exists = references.contains { $0.kind == .branch && $0.name == name }
        newBranch = name.isEmpty || exists ? nil : name
    }
}
