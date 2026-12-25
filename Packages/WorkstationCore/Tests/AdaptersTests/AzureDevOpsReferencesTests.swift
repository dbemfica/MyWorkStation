import Foundation
import Testing
import Domain
import Application
import TestSupport
@testable import Adapters

@Suite("Azure DevOps: itens do menu #")
struct AzureDevOpsReferencesTests {
    static let org = "https://dev.azure.com/exemplo"
    static let version = "api-version=7.1"
    static let batch = org + "/_apis/wit/workitemsbatch?" + version

    private func wiql(_ top: Int, project: String = "") -> String { "\(Self.org)\(project)/_apis/wit/wiql?$top=\(top)&\(Self.version)" }
    private func pulls(_ project: String, _ status: String) -> String {
        "\(Self.org)/\(project)/_apis/git/pullrequests?searchCriteria.status=\(status)&$top=50&\(Self.version)"
    }
    private func pull(_ number: Int, _ project: String, _ status: String, draft: Bool = false) -> String {
        #"{"pullRequestId":\#(number),"title":"PR \#(number)","status":"\#(status)","isDraft":\#(draft),"repository":{"name":"app","project":{"name":"\#(project)"}},"creationDate":"2026-12-02T10:00:00Z"}"#
    }

    private func make(project: String = "") async -> (AzureDevOpsConnector, FakeHTTPClient) {
        let http = FakeHTTPClient()
        http.on(Self.org + "/_apis/projects?$top=100&$skip=0&" + Self.version, body: #"{"value":[{"name":"Loja"},{"name":"Portal"}]}"#)
        for name in ["Loja", "Portal"] {
            for status in ["active", "completed", "abandoned"] { http.on(pulls(name, status), body: #"{"value":[]}"#) }
        }
        let connector = AzureDevOpsConnector(http: http, secrets: InMemorySecretStore([Self.org: "pat-ficticio"]))
        await connector.apply(configuration: ["organization": Self.org, "project": project])
        return (connector, http)
    }

    private func card(_ http: FakeHTTPClient, top: Int, id: Int, state: String) {
        http.on(wiql(top), method: "POST", body: #"{"workItems":[{"id":\#(id)}]}"#)
        http.on(Self.batch, method: "POST", body: """
        {"value":[{"id":\(id),"rev":1,"fields":{"System.TeamProject":"Loja","System.Title":"Carrinho","System.WorkItemType":"Bug","System.State":"\(state)"}}]}
        """)
    }

    private func queries(_ http: FakeHTTPClient) throws -> [String] {
        try http.requests.filter { $0.url?.path.hasSuffix("/wiql") == true }
            .compactMap { try JSONValue.parse(#require($0.httpBody))["query"]?.string }
    }

    @Test func openOnesAreMyCardsAndThePullRequestsOfEveryProject() async throws {
        let (c, http) = await make()
        card(http, top: 1000, id: 482, state: "Resolved")
        http.on(pulls("Portal", "active"), body: "{\"value\":[\(pull(31, "Portal", "active", draft: true))]}")
        let found = try await c.openReferences(repository: "")
        #expect(found.map(\.number) == [482, 31])
        #expect(found[0].kind == .workItem)
        #expect(found[0].source == ConnectorID("azure-devops"))
        #expect(found[0].repository == "Loja")
        #expect(found[0].typeName == "Bug")
        #expect(found[0].stateName == "Resolved")
        #expect(found[0].isOpen)
        #expect(found[0].url?.absoluteString == Self.org + "/Loja/_workitems/edit/482")
        #expect(found[1].kind == .pullRequest)
        #expect(found[1].repository == "Portal/app")
        #expect(found[1].state == .draft)
        let query = try #require(try queries(http).first)
        #expect(query.contains("@Me") && query.contains("NOT IN ('Closed'"))
    }

    @Test func recentClosedOnesAreMyCardsAndFinishedPullRequests() async throws {
        let (c, http) = await make()
        card(http, top: 30, id: 9, state: "Closed")
        http.on(pulls("Loja", "completed"), body: "{\"value\":[\(pull(20, "Loja", "completed"))]}")
        http.on(pulls("Portal", "abandoned"), body: "{\"value\":[\(pull(21, "Portal", "abandoned"))]}")
        let found = try await c.closedReferences(repository: "", query: ReferenceQuery(""))
        #expect(found.map(\.number) == [9, 20, 21])
        #expect(found.map(\.state) == [.closed, .merged, .closed])
        let query = try #require(try queries(http).first)
        #expect(query.contains("[System.AssignedTo] = @Me") && query.contains("[System.State] IN ('Closed'"))
        #expect(!query.contains("CONTAINS") && !query.contains("@project"))
    }

    @Test func titleSearchEscapesQuotesAndReadsNoPullRequest() async throws {
        let (c, http) = await make()
        http.on(wiql(30), method: "POST", body: #"{"workItems":[]}"#)
        #expect(try await c.closedReferences(repository: "", query: ReferenceQuery(kind: nil, text: "d'água")).isEmpty)
        #expect(try queries(http).first?.contains("[System.Title] CONTAINS 'd''água'") == true)
        #expect(!http.requests.contains { $0.url?.path.contains("pullrequests") == true })
    }

    @Test func aNumberIsReadDirectlyWhateverItsState() async throws {
        let (c, http) = await make()
        card(http, top: 30, id: 31, state: "Closed")
        http.on(Self.org + "/_apis/git/pullrequests/31?" + Self.version, body: pull(31, "Loja", "completed"))
        let found = try await c.closedReferences(repository: "", query: ReferenceQuery("31"))
        #expect(found.map(\.kind) == [.workItem, .pullRequest])
        let query = try #require(try queries(http).first)
        #expect(query.contains("[System.Id] = 31") && query.contains("@Me") && !query.contains("[System.State]"))
    }

    @Test func aMissingNumberIsNotAFailure() async throws {
        let (c, http) = await make()
        http.on(wiql(30), method: "POST", body: #"{"workItems":[]}"#)
        http.on(Self.org + "/_apis/git/pullrequests/99?" + Self.version, status: 404, body: "{}")
        #expect(try await c.closedReferences(repository: "", query: ReferenceQuery("99")).isEmpty)
        // Além do limite do serviço, nenhum item existe.
        #expect(try await c.closedReferences(repository: "", query: ReferenceQuery("99999999999")).isEmpty)
    }

    @Test func aConfiguredProjectRestrictsEverything() async throws {
        let (c, http) = await make(project: "Loja")
        http.on(wiql(30, project: "/Loja"), method: "POST", body: #"{"workItems":[]}"#)
        http.on(Self.org + "/Loja/_apis/git/pullrequests/31?" + Self.version, body: pull(31, "Loja", "completed"))
        #expect(try await c.closedReferences(repository: "", query: ReferenceQuery("31")).map(\.number) == [31])
        #expect(try queries(http).first?.contains("[System.TeamProject] = @project") == true)
        #expect(!http.requests.contains { $0.url?.path.contains("Portal") == true })
    }

    @Test func thePrefixReadsOnlyThatKindAndIssuesAreNotFromAzure() async throws {
        let (c, http) = await make()
        http.on(wiql(30), method: "POST", body: #"{"workItems":[]}"#)
        #expect(try await c.closedReferences(repository: "", query: ReferenceQuery("card/31")).isEmpty)
        #expect(http.requests.count == 1)
        #expect(try await c.closedReferences(repository: "", query: ReferenceQuery("issue/31")).isEmpty)
        #expect(http.requests.count == 1)
    }

    @Test func aPATWithoutOneScopeStillShowsTheOther() async throws {
        let (c, http) = await make()
        card(http, top: 1000, id: 482, state: "Active")
        for name in ["Loja", "Portal"] { http.on(pulls(name, "active"), status: 403, body: "{}") }
        #expect(try await c.openReferences(repository: "").map(\.number) == [482])
        http.on(wiql(1000), method: "POST", status: 403, body: "{}")
        await #expect(throws: WorkError.self) { try await c.openReferences(repository: "") }
    }
}
