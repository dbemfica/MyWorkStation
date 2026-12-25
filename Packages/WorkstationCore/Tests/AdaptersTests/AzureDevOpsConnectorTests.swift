import Foundation
import Testing
import Domain
import Application
import TestSupport
@testable import Adapters

enum AzureFixture {
    static func text(_ name: String) -> String {
        let url = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures/azure")!
        return try! String(contentsOf: url, encoding: .utf8)
    }
}

/// Falha de rede em toda requisição cujo método esteja na lista.
private final class BrokenHTTPClient: HTTPClient, @unchecked Sendable {
    let base: FakeHTTPClient
    let code: URLError.Code
    let methods: Set<String>
    init(_ base: FakeHTTPClient, code: URLError.Code, methods: Set<String>) { self.base = base; self.code = code; self.methods = methods }
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        if methods.contains(request.httpMethod ?? "GET") { throw URLError(code) }
        return try await base.send(request)
    }
}

@Suite("Conector Azure DevOps (API REST simulada)")
struct AzureDevOpsConnectorTests {
    static let org = "https://dev.azure.com/exemplo"
    static let api = org + "/Projeto/_apis"
    static let version = "api-version=7.1"
    static let connection = org + "/_apis/connectionData?api-version=7.1-preview.1"
    static let project = org + "/_apis/projects/Projeto?" + version
    static let wiql = api + "/wit/wiql?$top=1000&" + version
    static let batch = api + "/wit/workitemsbatch?" + version
    static let item482 = api + "/wit/workitems/482?" + version
    static let pr31 = api + "/git/repositories/app/pullrequests/31"
    static let pat = "pat-ficticio"

    func make(pat: String? = Self.pat, configure: Bool = true, wrap: (FakeHTTPClient) -> any HTTPClient = { $0 })
        async -> (AzureDevOpsConnector, FakeHTTPClient) {
        let http = FakeHTTPClient()
        http.on(Self.connection, body: AzureFixture.text("connection"))
        http.on(Self.project, body: AzureFixture.text("project"))
        let connector = AzureDevOpsConnector(http: wrap(http), secrets: InMemorySecretStore(pat.map { [Self.org: $0] } ?? [:]))
        if configure { await connector.apply(configuration: ["organization": Self.org, "project": "Projeto"]) }
        return (connector, http)
    }

    func sent(_ http: FakeHTTPClient, _ method: String) -> [URLRequest] { http.requests.filter { $0.httpMethod == method } }
    func body(_ request: URLRequest?) throws -> JSONValue { try JSONValue.parse(#require(request?.httpBody)) }

    // MARK: Conexão

    @Test func missingConfigurationAsksForOrganizationAndProject() async {
        let (c, http) = await make(configure: false)
        guard case .error(let e) = await c.testConnection() else { Issue.record("esperava erro"); return }
        #expect(e.code == "azure-configuration")
        #expect(http.requests.isEmpty)
    }

    @Test func invalidOrganizationOrProjectIsRejected() async {
        let (c, http) = await make(configure: false)
        for (org, project) in [("https://evil.example.com/x", "Projeto"), (Self.org, "--query"), (Self.org, "..")] {
            await c.apply(configuration: ["organization": org, "project": project])
            guard case .error = await c.testConnection() else { Issue.record("esperava erro"); return }
        }
        #expect(http.requests.isEmpty)
    }

    @Test func missingPATIsExplainedWithoutAnyRequest() async {
        let (c, http) = await make(pat: nil)
        guard case .error(let e) = await c.connect() else { Issue.record("esperava erro"); return }
        #expect(e.code == "azure-pat")
        #expect(http.requests.isEmpty)
    }

    @Test func readyConfirmsProjectWithOfficialRead() async {
        let (c, http) = await make()
        guard case .ready(let d) = await c.testConnection() else { Issue.record("esperava pronto"); return }
        #expect(d.account == "pessoa@exemplo.test")
        #expect(d.organization == Self.org)
        #expect(d.project == "Projeto")
        #expect(http.requests.contains { $0.url?.absoluteString == Self.project })
    }

    @Test func patGoesOnlyInTheHeader() async {
        let (c, http) = await make()
        _ = await c.testConnection()
        let encoded = Data(":\(Self.pat)".utf8).base64EncodedString()
        #expect(!http.requests.isEmpty)
        for request in http.requests {
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Basic \(encoded)")
            #expect(!request.url!.absoluteString.contains(Self.pat))
        }
    }

    /// Sem PAT válido o serviço responde 401, 203 ou redireciona ao login.
    @Test(arguments: [401, 203, 302]) func expiredSessionIsDetected(status: Int) async {
        let (c, http) = await make()
        http.on(Self.connection, status: status, body: "<html>login</html>", headers: ["Content-Type": "text/html"])
        guard case .error(let e) = await c.testConnection() else { Issue.record("esperava erro"); return }
        #expect(e.code == "azure-pat-invalid")
        #expect(!"\(e)".contains(Self.pat))
    }

    /// Organizações com projetos públicos respondem 200 como anônimo a um PAT inválido.
    @Test func anonymousAnswerIsAnInvalidPAT() async {
        let (c, http) = await make()
        http.on(Self.connection, body: AzureFixture.text("connection-anonymous"))
        guard case .error(let e) = await c.testConnection() else { Issue.record("esperava erro"); return }
        #expect(e.code == "azure-pat-invalid")
    }

    @Test func insufficientPermissionOnProject() async {
        let (c, http) = await make()
        http.on(Self.project, status: 403, body: #"{"message":"TF400813: The user 'x' is not authorized to access this resource."}"#)
        guard case .insufficientPermission = await c.testConnection() else { Issue.record("esperava permissão insuficiente"); return }
    }

    @Test func noNetworkIsOffline() async {
        let (c, _) = await make { BrokenHTTPClient($0, code: .notConnectedToInternet, methods: ["GET"]) }
        #expect(await c.testConnection() == .offline(lastSync: nil))
    }

    @Test func capabilitiesFollowThePATScopes() async {
        let (c, http) = await make()
        http.on(Self.api + "/wit/wiql?$top=1&" + Self.version, method: "POST", body: #"{"workItems":[]}"#)
        http.on(Self.api + "/git/repositories?" + Self.version, status: 500, body: "{}")
        http.on(Self.api + "/build/definitions?$top=1&" + Self.version, status: 401)
        let caps = await c.capabilities()
        #expect(caps[.workItems] == .available)
        guard case .failed = caps[.repositories], case .failed = caps[.pullRequests] else { Issue.record("esperava falha"); return }
        guard case .absent(let reason) = caps[.automations] else { Issue.record("esperava ausente"); return }
        #expect(reason?.contains("Build") == true)
        #expect(caps[.notifications] == .available)
    }

    // MARK: Boards

    func boardResponses(_ http: FakeHTTPClient) {
        http.on(Self.wiql, method: "POST", body: AzureFixture.text("wiql"))
        http.on(Self.batch, method: "POST", body: AzureFixture.text("workitems-batch"))
    }

    @Test func assignedItemsComeFromWIQLWithExplicitOrgAndProject() async throws {
        let (c, http) = await make()
        boardResponses(http)
        let items = try await c.listAssigned()
        #expect(items.map(\.number) == [482, 483])
        #expect(items[0].kind == "Bug")
        #expect(items[0].revision == 7)
        #expect(items[0].labels == ["login", "urgente"])
        #expect(items[0].scope == "Projeto")
        #expect(items[0].url?.absoluteString == "https://dev.azure.com/exemplo/Projeto/_workitems/edit/482")
        #expect(try body(http.requests.first)["query"]?.string == AzureDevOpsConnector.assignedWIQL)
    }

    @Test func boardListsAllOpenItemsOfTheProject() async throws {
        let (c, http) = await make()
        boardResponses(http)
        #expect(try await c.listOpenItems().count == 2)
        #expect(AzureDevOpsConnector.openWIQL.contains("@project"))
        #expect(!AzureDevOpsConnector.openWIQL.contains("@Me"))
    }

    @Test func emptyBoardSkipsTheBatch() async throws {
        let (c, http) = await make()
        http.on(Self.wiql, method: "POST", body: #"{"workItems":[]}"#)
        #expect(try await c.listOpenItems().isEmpty)
        #expect(http.requests.count == 1)
    }

    /// Devolve cada lote em ordem invertida, para provar que a ordem da consulta prevalece.
    private final class ReversedBatches: HTTPClient, @unchecked Sendable {
        let lock = NSLock()
        var sizes: [Int] = []
        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let ids: [JSONValue] = request.url!.path.hasSuffix("wiql")
                ? (1...450).map { ["id": .number(Double($0))] }
                : try (JSONValue.parse(request.httpBody!)["ids"]?.array ?? []).reversed().map { ["id": $0, "fields": [:]] }
            if !request.url!.path.hasSuffix("wiql") { lock.withLock { sizes.append(ids.count) } }
            let json: JSONValue = request.url!.path.hasSuffix("wiql") ? ["workItems": .array(ids)] : ["value": .array(ids)]
            return (try json.data(), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
    }

    @Test func manyItemsAreReadInBatchesKeepingTheQueryOrder() async throws {
        let batches = ReversedBatches()
        let (c, _) = await make { _ in batches }
        #expect(try await c.listOpenItems().map(\.number) == Array(1...450))
        #expect(batches.sizes == [200, 200, 50])
    }

    @Test func fractionalDatesAreRead() {
        #expect(AzureDevOpsConnector.date("2026-12-02T10:00:00.1234567Z") == AzureDevOpsConnector.date("2026-12-02T10:00:00Z"))
        #expect(AzureDevOpsConnector.date("2026-12-02T10:00:00Z") != nil)
    }

    func stateResponses(_ http: FakeHTTPClient) {
        http.on(Self.api + "/wit/workitemtypes/Bug/states?" + Self.version, body: AzureFixture.text("states-bug"))
    }

    @Test func statesFollowProcessOrder() async throws {
        let (c, http) = await make()
        stateResponses(http)
        #expect(try await c.states(scope: "Projeto", kind: "Bug") == ["New", "Active", "Resolved", "Closed"])
    }

    func item(rev: Int = 7) -> WorkItem {
        WorkItem(number: 482, title: "Corrigir tela de login", scope: "Projeto", kind: "Bug", state: "Active", isOpen: true, revision: rev)
    }

    @Test func changingStateChecksRevisionAndUsesValidState() async throws {
        let (c, http) = await make()
        stateResponses(http)
        http.on(Self.item482, method: "PATCH", body: AzureFixture.text("workitem-482-resolved"))
        let updated = try await c.change(item(), .setState("Resolved"))
        #expect(updated.state == "Resolved")
        #expect(updated.revision == 8)
        #expect(updated.isOpen)
        let request = sent(http, "PATCH").first
        #expect(request?.value(forHTTPHeaderField: "Content-Type") == "application/json-patch+json")
        #expect(try body(request) == [["op": "test", "path": "/rev", "value": 7],
                                      ["op": "add", "path": "/fields/System.State", "value": "Resolved"]])
    }

    @Test func invalidStateIsRefusedWithoutWriting() async throws {
        let (c, http) = await make()
        stateResponses(http)
        await #expect(throws: WorkError.self) { try await c.change(item(), .setState("Done")) }
        #expect(sent(http, "PATCH").isEmpty)
    }

    @Test func staleRevisionIsAConflict() async throws {
        let (c, http) = await make()
        http.on(Self.item482, method: "PATCH", status: 412, body: #"{"message":"VS403351: Test Operation for path /rev failed."}"#)
        await #expect(throws: WorkError.conflict) { try await c.change(item(rev: 7), .edit(title: "Novo", body: nil)) }
    }

    @Test func closeUsesCompletedCategoryState() async throws {
        let (c, http) = await make()
        stateResponses(http)
        http.on(Self.item482, method: "PATCH",
                body: #"{"id":482,"rev":8,"fields":{"System.Title":"Corrigir tela de login","System.State":"Closed","System.WorkItemType":"Bug"}}"#)
        let closed = try await c.change(item(), .close)
        #expect(closed.state == "Closed")
        #expect(!closed.isOpen)
    }

    @Test func createdItemEncodesItsType() async throws {
        let (c, http) = await make()
        http.on(Self.api + "/wit/workitems/$User%20Story?" + Self.version, method: "POST", body: AzureFixture.text("workitem-482-rev7"))
        let created = try await c.createWorkItem(WorkItemDraft(scope: "Projeto", title: "Nova", body: "Corpo", kind: "User Story"))
        #expect(created.number == 482)
        #expect(try body(sent(http, "POST").first) == [["op": "add", "path": "/fields/System.Title", "value": "Nova"],
                                                       ["op": "add", "path": "/fields/System.Description", "value": "Corpo"]])
    }

    /// As telas tratam esse erro como resultado desconhecido e conferem o serviço antes de repetir.
    @Test(arguments: [URLError.Code.timedOut, .networkConnectionLost]) func interruptedWriteHasUnknownResult(code: URLError.Code) async {
        let (c, _) = await make { BrokenHTTPClient($0, code: code, methods: ["POST", "PATCH"]) }
        await #expect(throws: CommandError.timedOut(seconds: 30)) {
            try await c.createWorkItem(WorkItemDraft(scope: "Projeto", title: "x", body: "", kind: "Task"))
        }
        await #expect(throws: CommandError.timedOut(seconds: 30)) { try await c.change(item(), .edit(title: "x", body: nil)) }
    }

    /// As consultas também usam POST, mas repeti-las é seguro.
    @Test func interruptedQueryIsAPlainFailure() async {
        let (c, _) = await make { BrokenHTTPClient($0, code: .timedOut, methods: ["POST"]) }
        await #expect(throws: WorkError.self) { try await c.listOpenItems() }
    }

    // MARK: Repos

    @Test func repositoriesBranchesAndPullRequests() async throws {
        let (c, http) = await make()
        http.on(Self.api + "/git/repositories?" + Self.version, body: AzureFixture.text("repos"))
        http.on(Self.api + "/git/repositories/app/refs?filter=heads%2F&" + Self.version, body: AzureFixture.text("refs"))
        http.on(Self.api + "/git/repositories/app/pullrequests?searchCriteria.status=active&$top=50&" + Self.version, body: AzureFixture.text("prs"))
        let repos = try await c.listRepositories()
        #expect(repos.map(\.scope) == ["Projeto/app", "Projeto/infra"])
        #expect(repos[0].defaultBranch == "main")
        #expect(try await c.listBranches(repository: "Projeto/app") == ["main", "feature/login"])
        let prs = try await c.listPullRequests(repository: "Projeto/app")
        #expect(prs.map(\.number) == [31, 30])
        #expect(prs[0].sourceBranch == "feature/login")
        #expect(prs[0].review == .reviewRequired)
        #expect(prs[1].state == .draft)
        #expect(prs[1].review == .approved)
    }

    static let me = "33333333-3333-3333-3333-333333333333"
    let pr = PullRequest(number: 31, title: "x", repository: "Projeto/app")

    @Test func reviewAndMergeUseOfficialCommands() async throws {
        let (c, http) = await make()
        http.on(Self.pr31 + "/reviewers/\(Self.me)?" + Self.version, method: "PUT")
        http.on(Self.pr31 + "?" + Self.version, body: #"{"pullRequestId":31,"status":"active","lastMergeSourceCommit":{"commitId":"abc"}}"#)
        http.on(Self.pr31 + "?" + Self.version, method: "PATCH", body: #"{"pullRequestId":31,"status":"completed"}"#)
        try await c.review(pr, action: .approve, body: "")
        try await c.review(pr, action: .requestChanges, body: "")
        #expect(try sent(http, "PUT").map { try body($0)["vote"]?.number } == [10, -5])
        for method in [MergeMethod.merge, .squash, .rebase] { try await c.merge(pr, method: method) }
        let merges = try sent(http, "PATCH").map { try body($0) }
        #expect(merges.map { $0["completionOptions"]?["mergeStrategy"]?.string } == ["noFastForward", "squash", "rebase"])
        #expect(merges.allSatisfy { $0["status"]?.string == "completed" && $0["lastMergeSourceCommit"]?["commitId"]?.string == "abc" })
    }

    @Test func mergeStillPendingHasUnknownResult() async {
        let (c, http) = await make()
        http.on(Self.pr31 + "?" + Self.version, body: #"{"pullRequestId":31,"status":"active","lastMergeSourceCommit":{"commitId":"abc"}}"#)
        http.on(Self.pr31 + "?" + Self.version, method: "PATCH", body: #"{"pullRequestId":31,"status":"active"}"#)
        await #expect(throws: CommandError.timedOut(seconds: 30)) { try await c.merge(pr, method: .merge) }
    }

    @Test func commentOpensAThread() async throws {
        let (c, http) = await make()
        http.on(Self.pr31 + "/threads?" + Self.version, method: "POST")
        try await c.review(pr, action: .comment, body: "Olá")
        let sentBody = try body(sent(http, "POST").first)
        #expect(sentBody["comments"]?.array?.first?["content"]?.string == "Olá")
    }

    @Test func createPullRequestPassesValuesAsSeparateArguments() async throws {
        let (c, http) = await make()
        let title = "Nova tela; rm -rf ~"
        http.on(Self.api + "/git/repositories/app/pullrequests?" + Self.version, method: "POST", body: AzureFixture.text("pr-created"))
        let pr = try await c.createPullRequest(PullRequestDraft(repository: "Projeto/app", title: title, body: "Corpo",
                                                                sourceBranch: "feature/login", targetBranch: "main"))
        #expect(pr.number == 32)
        #expect(pr.repository == "Projeto/app")
        #expect(try body(sent(http, "POST").first) == ["title": .string(title), "description": "Corpo", "isDraft": false,
                                                       "sourceRefName": "refs/heads/feature/login", "targetRefName": "refs/heads/main"])
    }

    // MARK: Pipelines

    static let builds = api + "/build/builds"

    @Test func pipelinesRunsAndActions() async throws {
        let (c, http) = await make()
        http.on(Self.api + "/build/definitions?" + Self.version, body: AzureFixture.text("pipelines"))
        http.on(Self.builds + "?$top=30&queryOrder=queueTimeDescending&" + Self.version, body: AzureFixture.text("runs"))
        http.on(Self.builds + "?" + Self.version, method: "POST")
        http.on(Self.builds + "/701?" + Self.version, method: "PATCH")
        let pipelines = try await c.listPipelines(scope: "Projeto")
        #expect(pipelines.map(\.name) == ["CI", "Deploy"])
        let runs = try await c.listRuns(scope: "Projeto")
        #expect(runs.map(\.status) == [.failed, .running, .succeeded])
        #expect(runs[0].branch == "feature/login")
        #expect(runs[0].pipelineID == "5")
        try await c.dispatch(pipelines[1], ref: "main")
        try await c.cancel(runs[1])
        try await c.rerun(runs[0])
        #expect(try sent(http, "POST").map { try body($0) } == [
            ["definition": ["id": 6], "sourceBranch": "refs/heads/main"],
            ["definition": ["id": 5], "sourceBranch": "refs/heads/feature/login"],
        ])
        #expect(try body(sent(http, "PATCH").first) == ["status": "cancelling"])
    }

    @Test func dispatchWithoutRefUsesPipelineDefaultBranch() async throws {
        let (c, http) = await make()
        http.on(Self.builds + "?" + Self.version, method: "POST")
        try await c.dispatch(Pipeline(id: "6", name: "Deploy", scope: "Projeto", canDispatch: true), ref: "")
        #expect(try body(sent(http, "POST").first) == ["definition": ["id": 6]])
    }

    /// Execução de PR usa `refs/pull/…`, que não é uma branch.
    @Test func rerunKeepsAPullRequestRef() async throws {
        let (c, http) = await make()
        http.on(Self.builds + "?" + Self.version, method: "POST")
        try await c.rerun(PipelineRun(id: "1", title: "x", pipeline: "CI", scope: "Projeto", status: .failed, branch: "refs/pull/9/merge", pipelineID: "5"))
        #expect(try body(sent(http, "POST").first)["sourceBranch"] == "refs/pull/9/merge")
    }

    let run700 = PipelineRun(id: "700", title: "20261202.1", pipeline: "CI", scope: "Projeto", status: .failed)

    @Test func logSummaryIsRedactedAndPointsToBrowser() async throws {
        let (c, http) = await make()
        http.on(Self.builds + "/700?" + Self.version, body: AzureFixture.text("run-700"))
        http.on(Self.builds + "/700/timeline?" + Self.version, body: """
            {"records":[{"type":"Task","name":"Compilar","order":1,"result":"succeeded","log":{"id":3}},
                        {"type":"Task","name":"Testar","order":2,"result":"failed","log":{"id":4}}]}
            """)
        http.on(Self.builds + "/700/logs?" + Self.version, body: #"{"value":[{"id":3,"lineCount":10},{"id":4,"lineCount":5000}]}"#)
        http.on(Self.builds + "/700/logs/4?startLine=3000&" + Self.version, body: "falhou token=segredo-ficticio", headers: ["Content-Type": "text/plain"])
        let log = try await c.log(run700)
        #expect(log.contains("CI"))
        #expect(log.contains("_build/results?buildId=700"))
        #expect(log.contains("Testar"))
        #expect(log.contains("falhou"))
        #expect(!log.contains("segredo-ficticio"))
        #expect(!log.contains("Compilar"), "com falhas, só as tarefas que falharam")
    }

    @Test func logWithoutTimelineKeepsTheSummary() async throws {
        let (c, http) = await make()
        http.on(Self.builds + "/700?" + Self.version, body: AzureFixture.text("run-700"))
        http.on(Self.builds + "/700/timeline?" + Self.version, status: 404)
        #expect(try await c.log(run700).contains("_build/results?buildId=700"))
    }

    // MARK: Erros e Entrada

    @Test func errorsAreNormalized() {
        guard case .notPermitted(let m) = AzureDevOpsConnector.workError(.signIn, scope: .code) else { Issue.record("esperava permissão"); return }
        #expect(m.contains("Code"))
        #expect(AzureDevOpsConnector.workError(.http(status: 400, message: "TF26071: This work item has been changed by someone else", retryAfter: nil), scope: .work) == .conflict)
        guard case .failed(let e) = AzureDevOpsConnector.workError(.http(status: 404, message: "TF401019: repository does not exist", retryAfter: nil), scope: .code),
              case .failed(let limited) = AzureDevOpsConnector.workError(.http(status: 429, message: "", retryAfter: "12"), scope: .work) else {
            Issue.record("esperava falha"); return
        }
        #expect(e.code == "azure-not-found")
        #expect(limited.message.contains("12 s"))
    }

    @Test func inboxHasAssignedItemsAndReviewRequests() async throws {
        let (c, http) = await make()
        boardResponses(http)
        http.on(Self.api + "/git/pullrequests?searchCriteria.status=active&searchCriteria.reviewerId=\(Self.me)&$top=50&" + Self.version,
                body: AzureFixture.text("prs"))
        let items = try await c.inboxItems()
        #expect(items.filter { $0.kind == .assignment }.count == 2)
        #expect(items.filter { $0.kind == .reviewRequest }.count == 2)
        #expect(Set(items.map(\.id)).count == items.count)
    }

    /// Um PAT só de Work Items ainda alimenta a Entrada.
    @Test func inboxWorksWithoutCodeScope() async throws {
        let (c, http) = await make()
        boardResponses(http)
        http.on(Self.api + "/git/pullrequests?searchCriteria.status=active&searchCriteria.reviewerId=\(Self.me)&$top=50&" + Self.version, status: 401)
        #expect(try await c.inboxItems().count == 2)
    }
}
