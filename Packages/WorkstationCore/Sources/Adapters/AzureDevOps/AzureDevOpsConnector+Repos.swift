import Foundation
import Domain
import Application

/// Azure Repos: repositórios, branches e pull requests.
extension AzureDevOpsConnector {
    /// `projeto/repositório`; sem projeto no escopo, vale o configurado.
    private func location(_ scope: String) throws -> (project: String, path: String) {
        let parts = scope.split(separator: "/").map(String.init)
        guard let name = parts.last, Self.isSafeSegment(name) else {
            throw WorkError.failed(NormalizedError(code: "invalid-repository", message: AppText("adapters.invalidRepositoryScope", "Repositório inválido: \(scope).", scope)))
        }
        let project = try checkedProject(parts.count > 1 ? parts[parts.count - 2] : "")
        return (project, "git/repositories/\(AzureDevOpsClient.encode(name))")
    }

    private func location(_ pr: PullRequest) throws -> (project: String, path: String) {
        let repo = try location(pr.repository)
        return (repo.project, "\(repo.path)/pullrequests/\(pr.number)")
    }

    public func listRepositories() async throws -> [Repository] {
        let json = try await get("git/repositories", scope: .code)
        return (json["value"]?.array ?? []).compactMap { r in
            guard let name = r["name"]?.string else { return nil }
            let project = r["project"]?["name"]?.string ?? target.project
            return Repository(scope: "\(project)/\(name)", name: name, detail: project, isPrivate: true,
                              defaultBranch: r["defaultBranch"]?.string.map(Self.shortRef),
                              url: r["webUrl"]?.string.flatMap(URL.init(string:)))
        }
    }

    public func listBranches(repository: String) async throws -> [String] {
        let repo = try location(repository)
        let json = try await get("\(repo.path)/refs", in: repo.project, query: [("filter", "heads/")], scope: .code)
        return (json["value"]?.array ?? []).compactMap { $0["name"]?.string.map(Self.shortRef) }
    }

    public func listPullRequests(repository: String?) async throws -> [PullRequest] {
        guard let repository else { return try await pullRequestsOfEveryProject(query: []) }
        let repo = try location(repository)
        return try await pullRequests("\(repo.path)/pullrequests", in: repo.project, query: [])
    }

    func listReviewRequests() async throws -> [PullRequest] {
        try await pullRequestsOfEveryProject(query: [("searchCriteria.reviewerId", try await myID())])
    }

    /// O serviço lista PRs por projeto. Projetos sem acesso ficam de fora; qualquer outra falha aparece,
    /// porque uma lista parcial pareceria completa.
    func pullRequestsOfEveryProject(status: String = "active", query: [(String, String)]) async throws -> [PullRequest] {
        let results = try await concurrentMap(try await scopedProjects()) { project -> Result<[PullRequest], WorkError> in
            do { return .success(try await self.pullRequests("git/pullrequests", in: project, status: status, query: query)) }
            catch let e as WorkError { if case .notPermitted = e { return .failure(e) } else { throw e } }
        }
        let found = results.compactMap { try? $0.get() }
        if found.isEmpty, case .failure(let denied)? = results.first { throw denied }
        guard results.count > 1 else { return found.first ?? [] }
        return found.joined().sorted { ($0.updatedAt ?? .distantPast) > ($1.updatedAt ?? .distantPast) }
    }

    private func pullRequests(_ path: String, in project: String, status: String = "active", query: [(String, String)]) async throws -> [PullRequest] {
        let json = try await get(path, in: project, query: [("searchCriteria.status", status)] + query + [("$top", "50")], scope: .code)
        return (json["value"]?.array ?? []).compactMap { pullRequest($0, project: project) }
    }

    func pullRequest(_ p: JSONValue, project: String) -> PullRequest? {
        guard let n = p["pullRequestId"]?.number.map(Int.init), let repo = p["repository"]?["name"]?.string else { return nil }
        let project = p["repository"]?["project"]?["name"]?.string ?? project
        let status = p["status"]?.string ?? "active"
        let state: PullRequest.State = status == "completed" ? .merged : status == "abandoned" ? .closed
            : p["isDraft"]?.bool == true ? .draft : .open
        let votes = (p["reviewers"]?.array ?? []).compactMap { $0["vote"]?.number.map(Int.init) }
        let review: ReviewState = votes.contains { $0 < 0 } ? .changesRequested : votes.contains { $0 > 0 } ? .approved
            : votes.isEmpty ? .none : .reviewRequired
        return PullRequest(number: n, title: p["title"]?.string ?? "", repository: "\(project)/\(repo)",
                           author: p["createdBy"]?["displayName"]?.string,
                           sourceBranch: p["sourceRefName"]?.string.map(Self.shortRef),
                           targetBranch: p["targetRefName"]?.string.map(Self.shortRef), state: state, review: review,
                           url: webURL("_git/\(AzureDevOpsClient.encode(repo))/pullrequest/\(n)", project: project), updatedAt: Self.date(p["creationDate"]))
    }

    public func pullRequest(repository: String, number: Int) async throws -> PullRequest? {
        let repo = try location(repository)
        return pullRequest(try await get("\(repo.path)/pullrequests/\(number)", in: repo.project, scope: .code), project: repo.project)
    }

    public func createPullRequest(_ draft: PullRequestDraft) async throws -> PullRequest {
        let repo = try location(draft.repository)
        let json = try await request("POST", "\(repo.path)/pullrequests", in: repo.project, body: [
            "title": .string(draft.title), "description": .string(draft.body), "isDraft": .bool(draft.isDraft),
            "sourceRefName": .string(Self.fullRef(draft.sourceBranch)), "targetRefName": .string(Self.fullRef(draft.targetBranch)),
        ], scope: .code, isWrite: true)
        guard let pr = pullRequest(json, project: repo.project) else { throw Self.unexpected }
        return pr
    }

    public func review(_ pr: PullRequest, action: ReviewAction, body: String) async throws {
        let place = try location(pr)
        let vote: Int
        switch action {
        case .approve: vote = 10
        case .requestChanges: vote = -5
        case .comment:
            _ = try await request("POST", "\(place.path)/threads", in: place.project, body: [
                "comments": [["parentCommentId": 0, "content": .string(body), "commentType": "text"]], "status": "active",
            ], scope: .code, isWrite: true)
            return
        }
        let me = try await myID()
        _ = try await request("PUT", "\(place.path)/reviewers/\(AzureDevOpsClient.encode(me))", in: place.project, body: ["vote": .number(Double(vote))], scope: .code, isWrite: true)
    }

    public func merge(_ pr: PullRequest, method: MergeMethod) async throws {
        // O serviço exige o último commit de origem, para não concluir um PR que mudou.
        let place = try location(pr)
        let current = try await get(place.path, in: place.project, scope: .code)
        guard let commit = current["lastMergeSourceCommit"]?["commitId"]?.string else { throw Self.unexpected }
        let strategy = switch method {
        case .merge: "noFastForward"
        case .squash: "squash"
        case .rebase: "rebase"
        }
        let result = try await request("PATCH", place.path, in: place.project, body: [
            "status": "completed", "lastMergeSourceCommit": ["commitId": .string(commit)],
            "completionOptions": ["mergeStrategy": .string(strategy)],
        ], scope: .code, isWrite: true)
        // A conclusão pode seguir em segundo plano: o resultado fica desconhecido até a releitura do PR.
        if result["status"]?.string != "completed" { throw CommandError.timedOut(seconds: AzureDevOpsClient.timeout) }
    }
}
