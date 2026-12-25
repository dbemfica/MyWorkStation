import Foundation
import Testing
import Domain
import Application
import TestSupport
@testable import Adapters

/// Sem projeto configurado, o conector trabalha com todos os projetos que o PAT alcança.
@Suite("Azure DevOps: organização inteira")
struct AzureDevOpsOrganizationTests {
    static let org = "https://dev.azure.com/exemplo"
    static let version = "api-version=7.1"
    static let projects = org + "/_apis/projects?$top=100&$skip=0&" + version

    func make() async -> (AzureDevOpsConnector, FakeHTTPClient) {
        let http = FakeHTTPClient()
        http.on(Self.org + "/_apis/connectionData?api-version=7.1-preview.1", body: AzureFixture.text("connection"))
        http.on(Self.org + "/_apis/projects?$top=1&" + Self.version, body: #"{"value":[{"name":"Loja"}]}"#)
        http.on(Self.projects, body: #"{"value":[{"name":"Portal Web"},{"name":"Loja"}]}"#)
        let c = AzureDevOpsConnector(http: http, secrets: InMemorySecretStore([Self.org: "pat-ficticio"]))
        await c.apply(configuration: ["organization": Self.org, "project": ""])
        return (c, http)
    }

    func prs(_ project: String) -> String { Self.org + "/\(project)/_apis/git/pullrequests?searchCriteria.status=active&$top=50&" + Self.version }
    func pr(_ number: Int, _ project: String, _ day: String) -> String {
        #"{"value":[{"pullRequestId":\#(number),"title":"PR","repository":{"name":"app","project":{"name":"\#(project)"}},"creationDate":"2026-12-\#(day)T10:00:00Z"}]}"#
    }

    @Test func connectsWithOnlyOrganizationAndPAT() async {
        let (c, _) = await make()
        guard case .ready(let d) = await c.testConnection() else { Issue.record("esperava pronto"); return }
        #expect(d.organization == Self.org)
        #expect(d.project == nil)
    }

    @Test func patWithoutAnyProjectIsExplained() async {
        let (c, http) = await make()
        http.on(Self.org + "/_apis/projects?$top=1&" + Self.version, body: #"{"value":[]}"#)
        guard case .insufficientPermission = await c.testConnection() else { Issue.record("esperava permissão insuficiente"); return }
    }

    @Test func projectsAreSortedAndAConfiguredOneRestrictsTheList() async throws {
        let (c, http) = await make()
        #expect(try await c.listProjects() == ["Loja", "Portal Web"])
        await c.apply(configuration: ["organization": Self.org, "project": "Loja"])
        let before = http.requests.count
        #expect(try await c.listProjects() == ["Loja"])
        #expect(http.requests.count == before)
    }

    @Test func projectsAreReadPageByPage() async throws {
        let (c, http) = await make()
        let page = (1...100).map { #"{"name":"P\#($0)"}"# }.joined(separator: ",")
        http.on(Self.projects, body: "{\"value\":[\(page)]}")
        http.on(Self.org + "/_apis/projects?$top=100&$skip=100&" + Self.version, body: #"{"value":[{"name":"Último"}]}"#)
        #expect(try await c.listProjects().count == 101)
    }

    @Test func assignedItemsComeFromEveryProjectWithTheirOwnScope() async throws {
        let (c, http) = await make()
        http.on(Self.org + "/_apis/wit/wiql?$top=1000&" + Self.version, method: "POST", body: #"{"workItems":[{"id":1},{"id":2}]}"#)
        http.on(Self.org + "/_apis/wit/workitemsbatch?" + Self.version, method: "POST", body: """
        {"value":[{"id":1,"rev":1,"fields":{"System.TeamProject":"Loja","System.WorkItemType":"Bug","System.State":"New"}},
                  {"id":2,"rev":1,"fields":{"System.TeamProject":"Portal Web","System.WorkItemType":"Task","System.State":"To Do"}}]}
        """)
        let items = try await c.listAssigned()
        #expect(items.map(\.scope) == ["Loja", "Portal Web"])
        #expect(items[1].url?.absoluteString == Self.org + "/Portal%20Web/_workitems/edit/2")
        let query = try JSONValue.parse(#require(http.requests.first?.httpBody))["query"]?.string ?? ""
        #expect(query.contains("@Me"))
        #expect(!query.contains("@project"))
    }

    @Test func statesAreReadAndCachedPerProject() async throws {
        let (c, http) = await make()
        http.on(Self.org + "/Loja/_apis/wit/workitemtypes/Task/states?" + Self.version, body: #"{"value":[{"name":"To Do"},{"name":"Done"}]}"#)
        http.on(Self.org + "/Portal%20Web/_apis/wit/workitemtypes/Task/states?" + Self.version, body: #"{"value":[{"name":"New"},{"name":"Closed"}]}"#)
        #expect(try await c.states(scope: "Loja", kind: "Task") == ["To Do", "Done"])
        #expect(try await c.states(scope: "Portal Web", kind: "Task") == ["New", "Closed"])
        _ = try await c.states(scope: "Loja", kind: "Task")
        #expect(http.requests.count == 2)
    }

    @Test func writesGoToTheProjectOfTheItem() async throws {
        let (c, http) = await make()
        let saved = #"{"id":9,"rev":2,"fields":{"System.TeamProject":"Portal Web","System.Title":"Novo"}}"#
        http.on(Self.org + "/Portal%20Web/_apis/wit/workitems/$Task?" + Self.version, method: "POST", body: saved)
        http.on(Self.org + "/Portal%20Web/_apis/wit/workitems/9?" + Self.version, method: "PATCH", body: saved)
        let item = try await c.createWorkItem(WorkItemDraft(scope: "Portal Web", title: "Novo", body: "", kind: "Task"))
        #expect(item.scope == "Portal Web")
        #expect(try await c.change(item, .edit(title: "Novo", body: nil)).number == 9)
    }

    @Test func creatingWithoutAProjectIsRefusedWithoutWriting() async {
        let (c, http) = await make()
        await #expect(throws: WorkError.self) { try await c.createWorkItem(WorkItemDraft(scope: "", title: "x", body: "", kind: "Task")) }
        #expect(http.requests.isEmpty)
    }

    @Test func repositoriesAndBranchesKeepTheirProject() async throws {
        let (c, http) = await make()
        http.on(Self.org + "/_apis/git/repositories?" + Self.version,
                body: #"{"value":[{"name":"app","project":{"name":"Loja"}},{"name":"app","project":{"name":"Portal Web"}}]}"#)
        http.on(Self.org + "/Portal%20Web/_apis/git/repositories/app/refs?filter=heads%2F&" + Self.version, body: AzureFixture.text("refs"))
        #expect(try await c.listRepositories().map(\.scope) == ["Loja/app", "Portal Web/app"])
        #expect(try await c.listBranches(repository: "Portal Web/app").contains("main"))
    }

    @Test func pullRequestsOfEveryProjectAreMergedMostRecentFirst() async throws {
        let (c, http) = await make()
        http.on(prs("Loja"), body: pr(1, "Loja", "01"))
        http.on(prs("Portal%20Web"), body: pr(2, "Portal Web", "05"))
        let found = try await c.listPullRequests(repository: nil)
        #expect(found.map(\.id) == ["Portal Web/app#2", "Loja/app#1"])
        #expect(found[0].url?.absoluteString == Self.org + "/Portal%20Web/_git/app/pullrequest/2")
    }

    /// A pessoa pode ver um projeto sem ter acesso aos repositórios dele.
    @Test func aProjectWithoutAccessDoesNotHideTheOthers() async throws {
        let (c, http) = await make()
        http.on(prs("Loja"), status: 403, body: "{}")
        http.on(prs("Portal%20Web"), body: pr(2, "Portal Web", "05"))
        #expect(try await c.listPullRequests(repository: nil).map(\.number) == [2])
        http.on(prs("Portal%20Web"), status: 403, body: "{}")
        await #expect(throws: WorkError.self) { try await c.listPullRequests(repository: nil) }
    }

    /// Uma lista parcial por falha do serviço pareceria completa.
    @Test func aServiceFailureIsNotHidden() async {
        let (c, http) = await make()
        http.on(prs("Loja"), status: 500, body: "{}")
        http.on(prs("Portal%20Web"), body: pr(2, "Portal Web", "05"))
        await #expect(throws: WorkError.self) { try await c.listPullRequests(repository: nil) }
    }

    @Test func pipelinesUseTheChosenProject() async throws {
        let (c, http) = await make()
        http.on(Self.org + "/Portal%20Web/_apis/build/definitions?" + Self.version, body: AzureFixture.text("pipelines"))
        http.on(Self.org + "/Portal%20Web/_apis/build/builds?" + Self.version, method: "POST")
        let pipelines = try await c.listPipelines(scope: "Portal Web")
        #expect(pipelines.map(\.scope) == ["Portal Web", "Portal Web"])
        try await c.dispatch(pipelines[0], ref: "")
        #expect(http.requests.last?.url?.path.contains("Portal Web") == true)
    }

    @Test func pipelineCapabilityNeedsOnlyOneReachableProject() async {
        let (c, http) = await make()
        http.on(Self.org + "/Loja/_apis/build/definitions?$top=1&" + Self.version, status: 403, body: "{}")
        http.on(Self.org + "/Portal%20Web/_apis/build/definitions?$top=1&" + Self.version, body: #"{"value":[]}"#)
        #expect(await c.capabilities()[.automations] == .available)
    }
}

@Suite("Azure DevOps no trilho")
struct AzureDevOpsRailTests {
    static let id = ConnectorDescriptors.azureDevOps.id

    func rail(_ state: ConnectionState) -> [RailItem] {
        RailComposer.compose(descriptors: [ConnectorDescriptors.azureDevOps], states: [Self.id: state], enabled: [Self.id],
                             capabilities: [Self.id: [.workItems: .absent(reason: nil), .automations: .available]])
            .filter { $0.connectorID == Self.id }
    }

    /// Um PAT sem algum escopo ainda mostra o ícone; a tela esconde só a área sem acesso.
    @Test func connectedAzureHasOneBrandedIcon() {
        let items = rail(.ready(ConnectionDetails()))
        #expect(items.map(\.id) == ["azure-devops.main"])
        #expect(items.first?.brandMark == "AzureDevOpsMark")
        #expect(rail(.disconnected).isEmpty)
    }

    @Test func chosenProjectSurvivesARestart() throws {
        var prefs = Preferences()
        prefs.selectedProjects["azure-devops"] = "Loja"
        #expect(try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(prefs)).selectedProjects == ["azure-devops": "Loja"])
        #expect(try JSONDecoder().decode(Preferences.self, from: Data("{}".utf8)).selectedProjects.isEmpty)
    }
}
