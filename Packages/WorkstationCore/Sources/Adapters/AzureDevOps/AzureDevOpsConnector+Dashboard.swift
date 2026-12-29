import Foundation
import Domain
import Application

/// Dashboard no Azure DevOps. Boards e Repos dependem de escopos diferentes do PAT: sem um deles, a outra parte ainda aparece.
extension AzureDevOpsConnector: DashboardSourcePort {
    private static let itemLimit = 200
    private static let pullLimit = 100
    private static let commitLimit = 1000
    private static let dueFields = ["Microsoft.VSTS.Scheduling.DueDate", "Microsoft.VSTS.Scheduling.TargetDate"]
    private static let closedField = "Microsoft.VSTS.Common.ClosedDate"
    private static let textFields = ["System.Description", "Microsoft.VSTS.TCM.ReproSteps"]

    public func dashboardPlan() async throws -> DashboardPlan {
        let me = try await myID()
        async let work = permitted { try await self.assignedItems() }
        async let code = permitted { () -> (authored: Found, reviews: Found) in
            // Lidos antes para as duas consultas não repetirem a leitura.
            _ = try await self.scopedProjects()
            async let authored = self.pulls(status: "active", [("searchCriteria.creatorId", me)]) { self.pullItem($0, $1) }
            async let reviews = self.pulls(status: "active", [("searchCriteria.reviewerId", me)]) { pull, project in
                guard pull["createdBy"]?["id"]?.string != me, Self.vote(of: me, in: pull) == 0 else { return nil }
                return self.pullItem(pull, project)
            }
            return try await (authored, reviews)
        }
        let (items, requests) = try await (work, code)
        try Self.requireAccess(items, requests)
        let found = [try? items.get(), try? requests.get().authored, try? requests.get().reviews]
        return DashboardPlan(assigned: found[0]?.items ?? [], authored: found[1]?.items ?? [], reviews: found[2]?.items ?? [],
                             isTruncated: found.contains { $0?.isTruncated == true })
    }

    public func dashboardHistory(in week: DashboardWeek) async throws -> DashboardHistory {
        let me = try await myID()
        async let work = permitted { try await self.completedItems(in: week) }
        async let code = permitted { () -> (merged: Found, reviewed: Found, commits: (list: [DashboardCommit], isTruncated: Bool)) in
            _ = try await self.scopedProjects()
            let closed = [("searchCriteria.queryTimeRangeType", "closed"), ("searchCriteria.minTime", week.start.formatted(.iso8601)),
                          ("searchCriteria.maxTime", week.end.formatted(.iso8601))]
            /// O período também é conferido aqui, para o resultado não depender do filtro do serviço.
            @Sendable func closedItem(_ pull: JSONValue, _ project: String) -> DashboardItem? {
                guard let date = Self.date(pull["closedDate"]), week.contains(date) else { return nil }
                return self.pullItem(pull, project, date: date)
            }
            async let merged = self.pulls(status: "completed", [("searchCriteria.creatorId", me)] + closed, closedItem)
            // A lista não traz a data do voto: vale a de encerramento do PR.
            async let reviewed = self.pulls(status: "all", [("searchCriteria.reviewerId", me)] + closed) { pull, project in
                guard pull["createdBy"]?["id"]?.string != me, (Self.vote(of: me, in: pull) ?? 0) != 0 else { return nil }
                return closedItem(pull, project)
            }
            async let commits = self.commits(in: week)
            return try await (merged, reviewed, commits)
        }
        let (items, repos) = try await (work, code)
        try Self.requireAccess(items, repos)
        let completed = try? items.get(), found = try? repos.get()
        return DashboardHistory(week: week, commits: found?.commits.list ?? [], merged: found?.merged.items ?? [], completed: completed?.items ?? [],
                                reviewed: found?.reviewed.items ?? [],
                                isTruncated: [completed?.isTruncated, found?.merged.isTruncated, found?.reviewed.isTruncated, found?.commits.isTruncated].contains(true))
    }

    private struct Found: Sendable {
        var items: [DashboardItem] = []
        var isTruncated = false
    }

    // MARK: Permissão

    private func permitted<T: Sendable>(_ read: @Sendable () async throws -> T) async throws -> Result<T, WorkError> {
        do { return .success(try await read()) }
        catch let e as WorkError { if case .notPermitted = e { return .failure(e) } else { throw e } }
    }

    private static func requireAccess<A, B>(_ first: Result<A, WorkError>, _ second: Result<B, WorkError>) throws {
        if case .failure(let denied) = first, case .failure = second { throw denied }
    }

    // MARK: Boards

    private func assignedItems() async throws -> Found {
        let query = target.project.isEmpty ? Self.organizationAssignedWIQL : Self.assignedWIQL
        let (rows, isTruncated) = try await rows(query)
        let types = Array(Set(rows.map { WorkItemType(scope: $0.item.scope, kind: $0.item.kind) }))
        // Sem as fases, o item ainda aparece, em A fazer.
        let phases = Dictionary(uniqueKeysWithValues: try await concurrentMap(types) { type in
            (type, (try? await self.statePhases(scope: type.scope, kind: type.kind)) ?? [:])
        })
        return Found(items: rows.compactMap { row in
            let phase = phases[WorkItemType(scope: row.item.scope, kind: row.item.kind)]?[row.item.state]
            // Estados concluídos com nome próprio do processo escapam do filtro da consulta.
            if phase == .completed || phase == .removed { return nil }
            return boardItem(row, phase: phase == .inProgress || phase == .resolved ? .active : .todo,
                             due: Self.dueFields.lazy.compactMap { Self.date(row.fields?[$0]) }.first)
        }, isTruncated: isTruncated)
    }

    private func completedItems(in week: DashboardWeek) async throws -> Found {
        var filters = ["[System.AssignedTo] = @Me", "[\(Self.closedField)] >= '\(week.start.formatted(.iso8601))'",
                       "[\(Self.closedField)] < '\(week.end.formatted(.iso8601))'", "[System.State] <> 'Removed'"]
        if !target.project.isEmpty { filters.append("[System.TeamProject] = @project") }
        let (rows, isTruncated) = try await rows("SELECT [System.Id] FROM WorkItems WHERE \(filters.joined(separator: " AND ")) ORDER BY [\(Self.closedField)] DESC")
        return Found(items: rows.compactMap { row in
            guard let date = Self.date(row.fields?[Self.closedField]), week.contains(date) else { return nil }
            return boardItem(row, date: date)
        }, isTruncated: isTruncated)
    }

    private typealias Row = (item: WorkItem, fields: JSONValue?)

    private func rows(_ query: String) async throws -> ([Row], isTruncated: Bool) {
        // `timePrecision` faz a consulta aceitar hora, e não só o dia.
        let json = try await request("POST", "wit/wiql", query: [("$top", String(Self.itemLimit + 1)), ("timePrecision", "true")],
                                     body: ["query": .string(query)], scope: .work)
        let ids = (json["workItems"]?.array ?? []).compactMap { $0["id"]?.number.map { Int($0) } }
        guard !ids.isEmpty else { return ([], false) }
        let batch = try await request("POST", "wit/workitemsbatch", body: [
            "ids": .array(ids.prefix(Self.itemLimit).map { .number(Double($0)) }),
            "fields": .array((Self.fields + Self.dueFields + [Self.closedField] + Self.textFields).map(JSONValue.string)),
            "errorPolicy": "omit",
        ], scope: .work)
        let found = Dictionary((batch["value"]?.array ?? []).compactMap { json in workItem(json).map { ($0.number, ($0, json["fields"])) } },
                               uniquingKeysWith: { first, _ in first })
        // O lote não garante a ordem da consulta.
        return (ids.compactMap { found[$0] }, ids.count > Self.itemLimit)
    }

    private func boardItem(_ row: Row, phase: DashboardItem.Phase = .todo, due: Date? = nil, date: Date? = nil) -> DashboardItem {
        let text = Self.textFields.lazy.compactMap { row.fields?[$0]?.string }.map(Self.plainText).first { !$0.isEmpty }
        return DashboardItem(source: descriptor.id, service: "Azure Boards", kind: .task, kindLabel: row.item.kind, reference: "#\(row.item.number)",
                             project: row.item.scope, title: row.item.title, summary: DashboardText.excerpt(text), phase: phase, due: due,
                             date: date ?? row.item.updatedAt, url: row.item.url, tags: row.item.labels)
    }

    // MARK: Repos

    /// O serviço lista PRs por projeto. Projetos sem acesso ficam de fora; se nenhum tiver acesso, falta o escopo.
    private func pulls(status: String, _ query: [(String, String)],
                       _ transform: @escaping @Sendable (JSONValue, String) -> DashboardItem?) async throws -> Found {
        let pages = try await concurrentMap(try await scopedProjects()) { project in
            try await self.permitted {
                let json = try await self.get("git/pullrequests", in: project, query: [("searchCriteria.status", status)] + query
                    + [("$top", String(Self.pullLimit))], scope: .code)
                let list = json["value"]?.array ?? []
                return Found(items: list.compactMap { transform($0, project) }, isTruncated: list.count >= Self.pullLimit)
            }
        }
        let found = pages.compactMap { try? $0.get() }
        if found.isEmpty, case .failure(let denied)? = pages.first { throw denied }
        return Found(items: found.flatMap(\.items), isTruncated: found.contains(where: \.isTruncated))
    }

    private static func vote(of id: String, in pull: JSONValue) -> Int? {
        (pull["reviewers"]?.array ?? []).first { $0["id"]?.string == id }?["vote"]?.number.map { Int($0) }
    }

    private func pullItem(_ json: JSONValue, _ project: String, date: Date? = nil) -> DashboardItem? {
        guard let pull = pullRequest(json, project: project) else { return nil }
        let status: String? = switch (pull.state, pull.review) {
        case (.draft, _): "Rascunho"
        case (.open, .approved): "Aprovado"
        case (.open, .changesRequested): "Mudanças pedidas"
        default: nil
        }
        return DashboardItem(source: descriptor.id, service: "Azure Repos", kind: .pullRequest, kindLabel: "PR", reference: "!\(pull.number)",
                             project: pull.repository, title: pull.title, summary: DashboardText.excerpt(json["description"]?.string),
                             status: status, date: date ?? pull.updatedAt, url: pull.url)
    }

    /// Commits da branch principal de cada repositório. O serviço só os lista por repositório.
    private func commits(in week: DashboardWeek) async throws -> (list: [DashboardCommit], isTruncated: Bool) {
        guard let account = try await myAccount() else { return ([], false) }
        let repositories = (try await get("git/repositories", scope: .code)["value"]?.array ?? []).compactMap { r -> (id: String, name: String, project: String)? in
            // Sem branch principal, o repositório está vazio; desativado, recusa a leitura.
            guard r["isDisabled"]?.bool != true, r["defaultBranch"]?.string != nil, let id = r["id"]?.string, let name = r["name"]?.string else { return nil }
            return (id, name, r["project"]?["name"]?.string ?? target.project)
        }
        let pages = try await concurrentMap(repositories) { repository in
            try await self.permitted {
                let json = try await self.get("git/repositories/\(AzureDevOpsClient.encode(repository.id))/commits", in: repository.project, query: [
                    ("searchCriteria.author", account), ("searchCriteria.fromDate", week.start.formatted(.iso8601)),
                    ("searchCriteria.toDate", week.end.formatted(.iso8601)), ("searchCriteria.$top", String(Self.commitLimit)),
                ], scope: .code)
                return (json["value"]?.array ?? []).compactMap { self.commit($0, in: "\(repository.project)/\(repository.name)") }
            }
        }
        let found = pages.compactMap { try? $0.get() }
        return (found.flatMap { $0 }.filter { week.contains($0.date) }, found.contains { $0.count >= Self.commitLimit })
    }

    private func commit(_ json: JSONValue, in project: String) -> DashboardCommit? {
        guard let id = json["commitId"]?.string, let date = Self.date(json["author"]?["date"]) else { return nil }
        return DashboardCommit(id: id, source: descriptor.id, service: "Azure Repos", project: project,
                               title: DashboardText.firstLine(json["comment"]?.string), date: date,
                               url: json["remoteUrl"]?.string.flatMap(URL.init(string:)))
    }
}
