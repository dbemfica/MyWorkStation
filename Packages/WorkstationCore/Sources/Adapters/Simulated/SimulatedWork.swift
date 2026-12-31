import Foundation
import Domain
import Application

/// Dados fictícios do Serviço simulado para validar telas de trabalho, confirmação e
/// Entrada sem contas reais. Tudo é identificado como simulado.
final class SimulatedWorkData: @unchecked Sendable {
    let lock = NSLock()
    var issues: [WorkItem] = [
        WorkItem(number: 1, title: "Exemplo simulado", scope: "simulado/projeto", state: "open", isOpen: true, assignee: "Simulado", labels: ["simulado"]),
        WorkItem(number: 2, title: "Outro exemplo", scope: "simulado/projeto", state: "open", isOpen: true, assignee: "Simulado"),
    ]
    var runs: [PipelineRun] = [
        PipelineRun(id: "1", title: "Build simulado", pipeline: "CI simulado", scope: "simulado/projeto", status: .failed, branch: "main"),
        PipelineRun(id: "2", title: "Deploy simulado", pipeline: "Deploy simulado", scope: "simulado/projeto", status: .running, branch: "main"),
    ]
    var actions: [String] = []
}

extension SimulatedServiceConnector: RepositoriesPort, WorkItemsPort, BoardPort, AutomationsPort, InboxSourcePort {
    public func listOpenItems() async throws -> [WorkItem] {
        work.lock.withLock { work.issues.filter(\.isOpen) + [WorkItem(number: 3, title: "Item de outra pessoa", scope: "simulado/projeto", state: "open", isOpen: true, assignee: "Colega simulado")] }
    }

    public func listRepositories() async throws -> [Repository] {
        [Repository(scope: "simulado/projeto", name: "projeto", detail: "Repositório fictício", defaultBranch: "main")]
    }
    public func listBranches(repository: String) async throws -> [String] { ["main", "simulado/feature"] }

    public func listAssigned() async throws -> [WorkItem] { work.lock.withLock { work.issues } }
    public func createWorkItem(_ draft: WorkItemDraft) async throws -> WorkItem {
        work.lock.withLock {
            let item = WorkItem(number: work.issues.count + 1, title: draft.title, scope: draft.scope, state: "open", isOpen: true)
            work.issues.append(item)
            return item
        }
    }
    public func change(_ item: WorkItem, _ change: WorkItemChange) async throws -> WorkItem {
        work.lock.withLock {
            guard let i = work.issues.firstIndex(where: { $0.id == item.id }) else { return item }
            switch change {
            case .close: work.issues[i].isOpen = false; work.issues[i].state = "closed"
            case .reopen: work.issues[i].isOpen = true; work.issues[i].state = "open"
            case .setState(let s): work.issues[i].state = s
            case .edit(let title, _): work.issues[i].title = title
            }
            work.actions.append("change:\(item.id)")
            return work.issues[i]
        }
    }
    public func states(scope: String, kind: String) async throws -> [String] { ["open", "closed"] }

    public func listPipelines(scope: String) async throws -> [Pipeline] {
        [Pipeline(id: "deploy", name: "Deploy simulado", scope: scope, canDispatch: true),
         Pipeline(id: "ci", name: "CI simulado", scope: scope, canDispatch: false)]
    }
    public func listRuns(scope: String) async throws -> [PipelineRun] { work.lock.withLock { work.runs } }
    public func dispatch(_ pipeline: Pipeline, ref: String) async throws {
        work.lock.withLock {
            work.runs.insert(PipelineRun(id: UUID().uuidString, title: "\(pipeline.name) (manual)", pipeline: pipeline.name,
                                         scope: pipeline.scope, status: .queued, branch: ref), at: 0)
        }
    }
    public func cancel(_ run: PipelineRun) async throws {
        work.lock.withLock { if let i = work.runs.firstIndex(of: run) { work.runs[i].status = .cancelled } }
    }
    public func rerun(_ run: PipelineRun) async throws {
        work.lock.withLock { if let i = work.runs.firstIndex(of: run) { work.runs[i].status = .queued } }
    }
    public func log(_ run: PipelineRun) async throws -> String { "Log simulado de \(run.title).\nNenhum serviço real foi consultado." }

    public func inboxItems() async throws -> [InboxItem] {
        work.lock.withLock {
            work.issues.filter(\.isOpen).map {
                InboxItem(id: "simulated:\($0.id)", source: descriptor.id, kind: .assignment, title: $0.title,
                          detail: .verbatim("Atribuição simulada · \($0.id)"))
            }
        }
    }
}
