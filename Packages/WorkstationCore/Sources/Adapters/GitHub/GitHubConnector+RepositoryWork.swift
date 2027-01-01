import Foundation
import Domain
import Application

extension GitHubConnector: RepositoryWorkPort {
    static let openIssueLimit = 200
    static let issueFields = "number,title,state,author,assignees,labels,createdAt,updatedAt,url"
    static let linksField = ",closingIssuesReferences"

    // MARK: Issues

    public func listIssues(repository: String) async throws -> IssueListing {
        try await listIssues(repository: repository, fields: Self.issueFields)
    }

    public func listIssuesWithHistory(repository: String) async throws -> IssueListing {
        try Self.checkScope(repository)
        let owner = repository.split(separator: "/")[0]
        async let catalog = try? ghJSON(["api", "orgs/\(owner)/issue-types"], scope: repository)
        var listing: IssueListing
        let fields = Self.issueFields + ",closedAt"
        do {
            listing = try await listIssues(repository: repository, fields: fields + ",issueType")
        } catch WorkError.failed(let error) where error.message.localizedCaseInsensitiveContains("unknown json field") {
            listing = try await listIssues(repository: repository, fields: fields)
        }
        listing.issueTypes = (await catalog)?.array?.compactMap { type in
            type["is_enabled"]?.bool == false ? nil : type["name"]?.string
        } ?? []
        return listing
    }

    private func listIssues(repository: String, fields: String) async throws -> IssueListing {
        try Self.checkScope(repository)
        func list(_ state: String, _ limit: Int) async throws -> [RepositoryIssue] {
            let json = try await ghJSON(["issue", "list", "-R", repository, "--state", state, "--limit", String(limit),
                                         "--json", fields], scope: repository)
            return (json.array ?? []).compactMap { Self.issue($0, repository: repository) }
        }
        // Uma a mais que o limite, para saber se a lista ficou incompleta.
        async let open = list("open", Self.openIssueLimit + 1)
        async let closed = list("closed", 30)
        let (opened, done) = try await (open, closed)
        return IssueListing(issues: Array(opened.prefix(Self.openIssueLimit)) + done, isTruncated: opened.count > Self.openIssueLimit)
    }

    public func issue(repository: String, number: Int) async throws -> RepositoryIssue {
        try Self.checkScope(repository)
        let json = try await ghJSON(["issue", "view", String(number), "-R", repository, "--json", Self.issueFields + ",body"], scope: repository)
        guard let issue = Self.issue(json, repository: repository) else { throw Self.unexpected }
        return issue
    }

    public func listLabels(repository: String) async throws -> [IssueLabel] {
        try Self.checkScope(repository)
        return Self.labels(try await ghJSON(["label", "list", "-R", repository, "--limit", "200", "--json", "name,color"], scope: repository))
    }

    public func createIssue(_ draft: IssueDraft) async throws -> Int {
        try Self.checkScope(draft.repository)
        let args = ["issue", "create", "-R", draft.repository, "--title", draft.title, "--body", draft.body]
            + draft.labels.flatMap { ["--label", Self.csv($0)] }
        let out = try await gh(args, scope: draft.repository).stdout
        guard let number = out.split(whereSeparator: \.isNewline).last?.split(separator: "/").last.flatMap({ Int($0) }) else {
            throw Self.unexpected
        }
        return number
    }

    public func updateIssue(_ original: RepositoryIssue, _ edit: IssueEdit) async throws {
        let current = try await issue(repository: original.repository, number: original.number)
        guard current.updatedAt == original.updatedAt else { throw WorkError.conflict }
        var args: [String] = []
        if edit.title != original.title { args += ["--title", edit.title] }
        if edit.body != original.body ?? "" { args += ["--body", edit.body] }
        let before = original.labels.map(\.name)
        for label in edit.labels where !before.contains(label) { args += ["--add-label", Self.csv(label)] }
        for label in before where !edit.labels.contains(label) { args += ["--remove-label", Self.csv(label)] }
        guard !args.isEmpty else { return }
        try await gh(["issue", "edit", String(original.number), "-R", original.repository] + args, scope: original.repository)
    }

    public func deleteIssue(repository: String, number: Int) async throws {
        try Self.checkScope(repository)
        try await gh(["issue", "delete", String(number), "-R", repository, "--yes"], scope: repository)
    }

    // MARK: Pull requests

    public func listRepositoryPullRequests(repository: String) async throws -> PullRequestListing {
        try Self.checkScope(repository)
        // "closed" inclui os mesclados.
        async let open = pullRequestJSON(["pr", "list", "-R", repository, "--state", "open", "--limit", "50"], Self.prFields, repository)
        async let closed = pullRequestJSON(["pr", "list", "-R", repository, "--state", "closed", "--limit", "10"], Self.prFields, repository)
        let results = try await [open, closed]
        return PullRequestListing(items: results.flatMap { ($0.json.array ?? []).compactMap { Self.repositoryPullRequest($0, repository) } },
                                  hasIssueLinks: results.allSatisfy(\.hasLinks))
    }

    public func pullRequestDetail(repository: String, number: Int) async throws -> PullRequestDetail {
        try Self.checkScope(repository)
        let json = try await pullRequestJSON(["pr", "view", String(number), "-R", repository],
                                             Self.prFields + ",body,createdAt,additions,deletions,changedFiles", repository).json
        guard let item = Self.repositoryPullRequest(json, repository) else { throw Self.unexpected }
        func count(_ key: String) -> Int { json[key]?.number.map { Int($0) } ?? 0 }
        return PullRequestDetail(item: item, body: json["body"]?.string ?? "", createdAt: Self.date(json["createdAt"]),
                                 additions: count("additions"), deletions: count("deletions"), changedFiles: count("changedFiles"))
    }

    public func pullRequestDiff(repository: String, number: Int) async throws -> String {
        try Self.checkScope(repository)
        return try await gh(["pr", "diff", String(number), "-R", repository, "--color", "never"], scope: repository, timeout: 60).stdout
    }

    /// Versões antigas do `gh` não informam as issues que o PR fecha; nelas, lê o resto sem esse campo.
    private func pullRequestJSON(_ args: [String], _ fields: String, _ repository: String) async throws -> (json: JSONValue, hasLinks: Bool) {
        do {
            return (try await ghJSON(args + ["--json", fields + Self.linksField], scope: repository), true)
        } catch WorkError.failed(let error) where error.message.lowercased().contains("unknown json field") {
            return (try await ghJSON(args + ["--json", fields], scope: repository), false)
        }
    }

    // MARK: Leitura

    private static var unexpected: WorkError {
        .failed(NormalizedError(code: "github-parse", message: AppText("adapters.unexpectedResponseFromGh", "Resposta inesperada do gh.")))
    }

    private static func issue(_ json: JSONValue, repository: String) -> RepositoryIssue? {
        guard let number = json["number"]?.number.map({ Int($0) }) else { return nil }
        return RepositoryIssue(number: number, title: json["title"]?.string ?? "", repository: repository,
                               isOpen: json["state"]?.string?.lowercased() != "closed", body: json["body"]?.string,
                               author: json["author"]?["login"]?.string,
                               assignees: (json["assignees"]?.array ?? []).compactMap { $0["login"]?.string },
                               labels: json["labels"].map(labels) ?? [], url: json["url"]?.string.flatMap(URL.init(string:)),
                               createdAt: date(json["createdAt"]), updatedAt: date(json["updatedAt"]),
                               closedAt: date(json["closedAt"]), issueType: json["issueType"]?["name"]?.string)
    }

    private static func labels(_ json: JSONValue) -> [IssueLabel] {
        (json.array ?? []).compactMap { label in label["name"]?.string.map { IssueLabel(name: $0, color: label["color"]?.string) } }
    }

    private static func repositoryPullRequest(_ json: JSONValue, _ repository: String) -> RepositoryPullRequest? {
        guard let pr = pullRequest(json, repository: repository) else { return nil }
        let closes = (json["closingIssuesReferences"]?.array ?? []).compactMap { reference -> Int? in
            let repo = reference["repository"]
            let scope = "\(repo?["owner"]?["login"]?.string ?? "")/\(repo?["name"]?.string ?? "")"
            guard scope.lowercased() == repository.lowercased() else { return nil }
            return reference["number"]?.number.map { Int($0) }
        }
        return RepositoryPullRequest(pullRequest: pr, closes: closes)
    }

    /// O `gh` lê cada `--label` como CSV: nomes com vírgula ou aspas precisam de aspas.
    private static func csv(_ value: String) -> String {
        guard value.contains(where: { $0 == "," || $0 == "\"" }) else { return value }
        return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
