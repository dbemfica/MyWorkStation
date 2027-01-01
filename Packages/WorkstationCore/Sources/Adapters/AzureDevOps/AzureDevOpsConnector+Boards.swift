import Foundation
import Domain
import Application

/// Azure Boards: consulta WIQL, leitura em lotes e escrita em JSON Patch.
extension AzureDevOpsConnector: WorkItemDetailPort, AssignedWorkHistoryPort {
    static let fields = ["System.Id", "System.TeamProject", "System.Title", "System.State", "System.WorkItemType", "System.AssignedTo", "System.Tags", "System.ChangedDate", "Microsoft.VSTS.Common.ClosedDate"]
    static let closedStates = ["Closed", "Done", "Removed", "Completed"]
    private static let open = "[System.State] NOT IN ('Closed', 'Done', 'Removed', 'Completed') ORDER BY [System.ChangedDate] DESC"
    static let openWIQL = "SELECT [System.Id] FROM WorkItems WHERE [System.TeamProject] = @project AND \(open)"
    static let assignedWIQL = "SELECT [System.Id] FROM WorkItems WHERE [System.TeamProject] = @project AND [System.AssignedTo] = @Me AND \(open)"
    /// Consultas da organização inteira, sem o filtro por projeto.
    static let organizationOpenWIQL = "SELECT [System.Id] FROM WorkItems WHERE \(open)"
    static let organizationAssignedWIQL = "SELECT [System.Id] FROM WorkItems WHERE [System.AssignedTo] = @Me AND \(open)"
    static let maximumItems = WorkBoard.maximumItems
    /// Limite do serviço por pedido de `workitemsbatch`.
    static let batchSize = 200

    public func listAssigned() async throws -> [WorkItem] { try await items(target.project.isEmpty ? Self.organizationAssignedWIQL : Self.assignedWIQL) }
    public func listOpenItems() async throws -> [WorkItem] { try await items(target.project.isEmpty ? Self.organizationOpenWIQL : Self.openWIQL) }

    public func listAssignedIncludingCompleted() async throws -> [WorkItem] {
        let project = target.project.isEmpty ? "" : "[System.TeamProject] = @project AND "
        return try await items("SELECT [System.Id] FROM WorkItems WHERE \(project)[System.AssignedTo] = @Me ORDER BY [System.ChangedDate] DESC")
    }

    public func listWorkItemTypes(in project: String) async throws -> [String] {
        let json = try await get("wit/workitemtypes", in: try checkedProject(project), scope: .work)
        return (json["value"]?.array ?? []).compactMap { $0["name"]?.string }
    }

    func wiql(_ query: String, top: Int) async throws -> [Int] {
        let json = try await request("POST", "wit/wiql", query: [("$top", String(top))], body: ["query": .string(query)], scope: .work)
        return (json["workItems"]?.array ?? []).compactMap { $0["id"]?.number.map(Int.init) }
    }

    func items(_ query: String, limit: Int = maximumItems) async throws -> [WorkItem] {
        let ids = try await wiql(query, top: limit)
        var found: [Int: WorkItem] = [:]
        for start in stride(from: 0, to: ids.count, by: Self.batchSize) {
            let batch = ids[start..<min(start + Self.batchSize, ids.count)]
            let json = try await request("POST", "wit/workitemsbatch", body: [
                "ids": .array(batch.map { .number(Double($0)) }),
                "fields": .array(Self.fields.map(JSONValue.string)),
                "errorPolicy": "omit",
            ], scope: .work)
            for item in (json["value"]?.array ?? []).compactMap(workItem) { found[item.number] = item }
        }
        // O lote não garante a ordem da consulta.
        return ids.compactMap { found[$0] }
    }

    func workItem(_ w: JSONValue) -> WorkItem? {
        guard let id = w["id"]?.number.map(Int.init) else { return nil }
        let f = w["fields"]
        let project = f?["System.TeamProject"]?.string ?? target.project
        let state = f?["System.State"]?.string ?? ""
        let tags = (f?["System.Tags"]?.string ?? "").split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return WorkItem(number: id, title: f?["System.Title"]?.string ?? "", scope: project,
                        kind: f?["System.WorkItemType"]?.string ?? "Item", state: state,
                        isOpen: !Self.closedStates.contains(state),
                        assignee: f?["System.AssignedTo"]?["displayName"]?.string, labels: tags,
                        url: webURL("_workitems/edit/\(id)", project: project), updatedAt: Self.date(f?["System.ChangedDate"]),
                        revision: w["rev"]?.number.map(Int.init), completedAt: Self.date(f?["Microsoft.VSTS.Common.ClosedDate"]))
    }

    /// Lê o item na hora: traz a revisão atual, além da descrição e da iteração.
    public func detail(of item: WorkItem) async throws -> WorkItemDetail {
        let json = try await get("wit/workitems/\(item.number)", in: try checkedProject(item.scope), scope: .work)
        guard var current = workItem(json) else { throw Self.unexpected }
        if json["fields"]?["System.TeamProject"] == nil { current.scope = item.scope }
        let text = Self.descriptionFields.lazy
            .compactMap { json["fields"]?[$0]?.string }.map(Self.plainText).first { !$0.isEmpty }
        return WorkItemDetail(item: current, description: text, iterationPath: json["fields"]?["System.IterationPath"]?.string)
    }

    static func plainText(_ text: String) -> String {
        guard HTMLText.isMarkup(text) else { return text.trimmingCharacters(in: .whitespacesAndNewlines) }
        return HTMLText.plain(text.replacing(/<li[^>]*>/.ignoresCase(), with: "• ").replacing(/<\/(li|h[1-6]|tr)>/.ignoresCase(), with: "\n"))
    }

    static func set(_ field: String, _ value: String) -> JSONValue {
        ["op": "add", "path": .string("/fields/\(field)"), "value": .string(value)]
    }

    func write(_ method: String, _ path: String, in project: String, _ patch: [JSONValue]) async throws -> JSONValue {
        try await request(method, path, in: project, body: .array(patch), contentType: "application/json-patch+json", scope: .work, isWrite: true)
    }

    public func createWorkItem(_ draft: WorkItemDraft) async throws -> WorkItem {
        let project = try checkedProject(draft.scope)
        let kind = draft.kind == "Issue" ? "Task" : draft.kind
        var patch = [Self.set("System.Title", draft.title)]
        if !draft.body.isEmpty { patch.append(Self.set("System.Description", draft.body)) }
        guard let item = workItem(try await write("POST", "wit/workitems/$\(AzureDevOpsClient.encode(kind))", in: project, patch)) else { throw Self.unexpected }
        return item
    }

    private func stateList(_ type: WorkItemType) async throws -> [WorkItemState] {
        if let cached = cachedStates(type) { return cached }
        let json = try await get("wit/workitemtypes/\(AzureDevOpsClient.encode(type.kind))/states", in: try checkedProject(type.scope), scope: .work)
        let list = (json["value"]?.array ?? []).compactMap { s in
            s["name"]?.string.map { WorkItemState(name: $0, category: s["category"]?.string ?? "") }
        }
        cacheStates(list, type: type)
        return list
    }

    public func states(scope: String, kind: String) async throws -> [String] {
        try await stateList(WorkItemType(scope: scope, kind: kind)).map(\.name)
    }

    public func statePhases(scope: String, kind: String) async throws -> [String: WorkItemPhase] {
        let list = try await stateList(WorkItemType(scope: scope, kind: kind))
        return Dictionary(list.compactMap { state in Self.phase(state.category).map { (state.name, $0) } }, uniquingKeysWith: { first, _ in first })
    }

    private static func phase(_ category: String) -> WorkItemPhase? {
        switch category {
        case "Proposed": .proposed
        case "InProgress": .inProgress
        case "Resolved": .resolved
        case "Completed": .completed
        case "Removed": .removed
        default: nil
        }
    }

    public func change(_ item: WorkItem, _ change: WorkItemChange) async throws -> WorkItem {
        // O serviço recusa a gravação inteira se a revisão mudou desde a leitura.
        var patch: [JSONValue] = item.revision.map { [["op": "test", "path": "/rev", "value": .number(Double($0))]] } ?? []
        switch change {
        case .close, .reopen, .setState:
            let states = try await stateList(WorkItemType(scope: item.scope, kind: item.kind))
            let target: String? = switch change {
            case .close: states.first { $0.category == "Completed" }?.name
            case .reopen: (states.first { $0.category == "InProgress" } ?? states.first { $0.category == "Proposed" })?.name
            case .setState(let s): states.contains { $0.name == s } ? s : nil
            case .edit: nil
            }
            guard let target else {
                throw WorkError.notPermitted(AppText("adapters.invalidStateForKindUseOne", "Estado inválido para \(item.kind). Use um dos estados do processo do projeto.", item.kind))
            }
            patch.append(Self.set("System.State", target))
        case .edit(let title, let body):
            patch.append(Self.set("System.Title", title))
            if let body { patch.append(Self.set("System.Description", body)) }
        }
        guard var updated = workItem(try await write("PATCH", "wit/workitems/\(item.number)", in: try checkedProject(item.scope), patch)) else { return item }
        updated.assignee = updated.assignee ?? item.assignee
        updated.labels = updated.labels.isEmpty ? item.labels : updated.labels
        return updated
    }
}
