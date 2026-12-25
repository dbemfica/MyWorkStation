import Foundation
import Domain
import Application

/// Issues e pull requests para citar no compositor. Só leitura, sem os checks nem a descrição.
extension GitHubConnector: RepositoryReferencesPort {
    private static let kinds: [RepositoryReference.Kind] = [.pullRequest, .issue]

    public func openReferences(repository: String) async throws -> [RepositoryReference] {
        try Self.checkScope(repository)
        return try await references(Self.kinds, ["--state", "open", "--limit", "200"], repository)
    }

    public func closedReferences(repository: String, query: ReferenceQuery) async throws -> [RepositoryReference] {
        try Self.checkScope(repository)
        let kinds = Self.kinds.filter { query.kind == nil || query.kind == $0 }
        // Cards não são do GitHub.
        guard !kinds.isEmpty else { return [] }
        if let number = query.number {
            for kind in kinds {
                if let found = try await reference(kind, number, repository) { return [found] }
            }
            return []
        }
        let text = query.text.replacingOccurrences(of: "\"", with: "")
        // Em pull requests, "closed" inclui os mesclados.
        return try await references(kinds, ["--state", "closed", "--limit", "30", "--search",
                                            (text.isEmpty ? "" : "\"\(text)\" in:title ") + "sort:updated-desc"], repository)
    }

    private func references(_ kinds: [RepositoryReference.Kind], _ filter: [String], _ repository: String) async throws -> [RepositoryReference] {
        async let pulls = kinds.contains(.pullRequest) ? list(.pullRequest, filter, repository) : []
        async let issues = kinds.contains(.issue) ? list(.issue, filter, repository) : []
        return try await pulls + issues
    }

    private func list(_ kind: RepositoryReference.Kind, _ filter: [String], _ repository: String) async throws -> [RepositoryReference] {
        do {
            let json = try await ghJSON([Self.command(kind), "list", "-R", repository] + filter + ["--json", Self.fields(kind)], scope: repository)
            return (json.array ?? []).compactMap { Self.reference($0, kind, repository) }
        } catch WorkError.failed(let error) where error.code == "github-issues-disabled" {
            return []
        }
    }

    private func reference(_ kind: RepositoryReference.Kind, _ number: Int, _ repository: String) async throws -> RepositoryReference? {
        do {
            let json = try await ghJSON([Self.command(kind), "view", String(number), "-R", repository, "--json", Self.fields(kind)], scope: repository)
            // `issue view` também responde pelo número de um pull request.
            if kind == .issue, json["url"]?.string?.contains("/pull/") == true { return nil }
            return Self.reference(json, kind, repository)
        } catch WorkError.failed(let error) where ["github-not-found", "github-issues-disabled"].contains(error.code) {
            return nil
        }
    }

    private static func command(_ kind: RepositoryReference.Kind) -> String { kind == .issue ? "issue" : "pr" }

    private static func fields(_ kind: RepositoryReference.Kind) -> String {
        "number,title,state," + (kind == .issue ? "" : "isDraft,") + "updatedAt,url"
    }

    private static func reference(_ json: JSONValue, _ kind: RepositoryReference.Kind, _ repository: String) -> RepositoryReference? {
        guard let number = json["number"]?.number.map({ Int($0) }) else { return nil }
        let state: RepositoryReference.State = switch json["state"]?.string?.lowercased() {
        case "closed": .closed
        case "merged": .merged
        default: json["isDraft"]?.bool == true ? .draft : .open
        }
        return RepositoryReference(kind: kind, number: number, title: json["title"]?.string ?? "", repository: repository, state: state,
                                   url: json["url"]?.string.flatMap(URL.init(string:)), updatedAt: date(json["updatedAt"]))
    }
}
