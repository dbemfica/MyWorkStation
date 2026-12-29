import Foundation
import Adapters

/// Azure DevOps simulado, usado somente com `-uiTesting`: conta e projetos fictícios, sem rede.
final class SimulatedAzureHTTP: HTTPClient, @unchecked Sendable {
    private let lock = NSLock()
    private var states = [1: "Active", 2: "To Do", 3: "Closed"]

    /// O item 1 passa do limite dos cards e o 2 tem uma tag mais larga que uma raia estreita. O 3 não tem tags.
    private static let tags = [1: "checkout; web; urgente; regressão; cliente-exemplo",
                               2: "portal; aguardando-validação-da-equipe-de-experiência-e-conteúdo"]

    private func state(_ id: Int) -> String { lock.withLock { states[id] ?? "" } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = request.url!
        let project = url.pathComponents.count > 3 && url.pathComponents[2] != "_apis" ? url.pathComponents[2] : "Loja"
        return (Data(body(url, project: project, sent: request.httpBody.map { String(decoding: $0, as: UTF8.self) } ?? "").utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }

    private func body(_ url: URL, project: String, sent: String) -> String {
        let path = url.path
        if path.hasSuffix("/connectionData") {
            return #"{"authenticatedUser":{"id":"u-sim","properties":{"Account":{"$value":"pessoa@exemplo.test"}}}}"#
        }
        if path.hasSuffix("/_apis/projects") { return #"{"value":[{"name":"Loja"},{"name":"Portal"}]}"# }
        if path.hasSuffix("/wiql"), sent.contains("State] IN") || sent.contains("System.Id] = 3 ") { return #"{"workItems":[{"id":3}]}"# }
        if path.hasSuffix("/wiql"), sent.contains("System.Id] =") { return #"{"workItems":[]}"# }
        if path.hasSuffix("/wiql"), ProcessInfo.processInfo.environment["MW_PRINTS"] != nil,
           sent.contains("AssignedTo] = @Me"), !sent.contains("State] NOT IN") {
            return #"{"workItems":[{"id":1},{"id":2},{"id":3},{"id":4}]}"#
        }
        if path.hasSuffix("/workitemtypes") {
            return #"{"value":[{"name":"Bug"},{"name":"Task"},{"name":"Feature"},{"name":"User Story"},{"name":"Epic"}]}"#
        }
        if path.hasSuffix("/wiql") { return #"{"workItems":[{"id":1},{"id":2}]}"# }
        if path.hasSuffix("/workitemtypes/Bug/states") {
            return #"{"value":[{"name":"New","category":"Proposed"},{"name":"Active","category":"InProgress"},{"name":"Resolved","category":"Resolved"},{"name":"Closed","category":"Completed"}]}"#
        }
        if path.hasSuffix("/workitemtypes/Task/states") {
            return #"{"value":[{"name":"To Do","category":"Proposed"},{"name":"Doing","category":"InProgress"},{"name":"Done","category":"Completed"}]}"#
        }
        if path.contains("/wit/workitems/"), let id = Int(url.lastPathComponent) {
            // Só a gravação de estado é simulada.
            if let patch = try? JSONSerialization.jsonObject(with: Data(sent.utf8)) as? [[String: Any]],
               let value = patch.first(where: { $0["path"] as? String == "/fields/System.State" })?["value"] as? String {
                lock.withLock { states[id] = value }
            }
            let title = [1: "Corrigir carrinho", 2: "Publicar portal"][id] ?? "Remover banner antigo"
            let owner = id == 2 ? "Portal" : "Loja"
            return """
            {"id":\(id),"rev":2,"fields":{"System.TeamProject":"\(owner)","System.Title":"\(title)","System.WorkItemType":"\(id == 1 ? "Bug" : "Task")","System.State":"\(state(id))","System.Tags":"\(Self.tags[id] ?? "")",
            "System.AssignedTo":{"displayName":"Pessoa Exemplo"},"System.IterationPath":"\(owner)\\\\Sprint 12",
            "System.Description":"<div>O carrinho perde os itens ao recarregar a página.</div><div>A lista deve voltar como estava.</div>"}}
            """
        }
        if path.hasSuffix("/workitemsbatch") {
            let previousWeek = Calendar(identifier: .iso8601).dateInterval(of: .weekOfYear, for: .now)?.start
                .addingTimeInterval(-86_400) ?? .distantPast
            let closedDate = previousWeek.ISO8601Format()
            return """
            {"value":[
            {"id":1,"rev":1,"fields":{"System.TeamProject":"Loja","System.Title":"Corrigir carrinho","System.WorkItemType":"Bug","System.State":"\(state(1))","System.Tags":"\(Self.tags[1]!)"}},
            {"id":2,"rev":1,"fields":{"System.TeamProject":"Portal","System.Title":"Publicar portal","System.WorkItemType":"Task","System.State":"\(state(2))","System.Tags":"\(Self.tags[2]!)"}},
            {"id":3,"rev":1,"fields":{"System.TeamProject":"Loja","System.Title":"Remover banner antigo","System.WorkItemType":"Task","System.State":"\(state(3))","Microsoft.VSTS.Common.ClosedDate":"\(closedDate)"}},
            {"id":4,"rev":1,"fields":{"System.TeamProject":"Portal","System.Title":"Revisar navegação","System.WorkItemType":"Task","System.State":"Done","Microsoft.VSTS.Common.ClosedDate":"2000-01-01T12:00:00Z"}}]}
            """
        }
        if path.hasSuffix("/git/pullrequests"), project == "Loja", url.query()?.contains("status=active") == true {
            return #"{"value":[{"pullRequestId":31,"title":"Ajustar vitrine","status":"active","repository":{"name":"app","project":{"name":"Loja"}}}]}"#
        }
        if path.hasSuffix("/build/definitions") { return #"{"value":[{"id":5,"name":"CI \#(project)"}]}"# }
        return #"{"value":[]}"#
    }
}
