import Foundation
import Testing
import Domain
import Application
@testable import Adapters

@Suite("Leitura do card para refinamento")
struct RefinementCardReadingTests {
    typealias Azure = AzureDevOpsConnectorTests
    let issue = RefinementCardReference(source: RepositoryReference.gitHub, kind: .issue, number: 7, scope: "exemplo/app", title: "Antigo", link: nil)
    let card = RefinementCardReference(source: SessionReference.azure, kind: .workItem, number: 482, scope: "Projeto", title: "Antigo", link: nil)
    static let item = Azure.api + "/wit/workitems/482?$expand=relations&" + Azure.version
    static let comments = Azure.api + "/wit/workItems/482/comments?$top=50&order=desc&api-version=7.1-preview.4"

    // MARK: GitHub

    let view = ["issue", "view", "7", "-R", "exemplo/app", "--json", "number,title,state,updatedAt,url,body"]
    let viewComments = ["issue", "view", "7", "-R", "exemplo/app", "--json", "comments"]

    func gitHub(body: String = "Corpo") -> (GitHubConnector, RecordingCommandRunner) {
        let (c, r, _) = GitHubConnectorTests().make()
        r.on(view, stdout: #"{"number":7,"title":"Atual","state":"OPEN","updatedAt":"2026-12-01T10:00:00Z","url":"https://github.com/exemplo/app/issues/7","body":"\#(body)"}"#)
        r.on(viewComments, stdout: #"{"comments":[{"author":{"login":"ana"},"createdAt":"2026-12-01T09:00:00Z","body":"Oi"}]}"#)
        return (c, r)
    }

    @Test func readsTheIssueWithCommentsAndLinks() async throws {
        let (c, _) = gitHub(body: "Veja [tela.png](https://github.com/user-attachments/assets/abc) e https://github.com/user-attachments/files/9/log.txt e https://exemplo.test/x.png")
        let read = try await c.refinementCard(issue)
        #expect(read.title == "Atual")
        #expect(read.state == "Aberta")
        #expect(read.version == "2026-12-01T10:00:00Z")
        #expect(read.criteria == nil)
        #expect(read.comments == [.init(author: "ana", date: GitHubConnector.date("2026-12-01T09:00:00Z"), text: "Oi")])
        #expect(read.attachments.map(\.name) == ["tela.png", "log.txt"])
    }

    @Test func issueWithoutDescriptionIsNotAnError() async throws {
        #expect(try await gitHub(body: "").0.refinementCard(issue).text.isEmpty)
    }

    @Test func onlyTheCommentsMayFail() async throws {
        let (c, r) = gitHub()
        r.on(viewComments, stderr: "HTTP 502", exit: 1)
        let read = try await c.refinementCard(issue)
        #expect(read.limits.commentsUnavailable)
        #expect(read.text == "Corpo")
    }

    @Test(arguments: [("HTTP 404: Not Found", "github-not-found"), ("error connecting to api.github.com", "github-offline"),
                      ("dial tcp: lookup api.github.com: no such host", "github-offline"), ("HTTP 502", "github-error")])
    func gitHubFailuresAreDistinct(_ stderr: String, _ code: String) async {
        let (c, r) = gitHub()
        r.on(view, stderr: stderr, exit: 1)
        await #expect { _ = try await c.refinementCard(issue) } throws: { error in
            guard case .failed(let e)? = error as? WorkError else { return false }
            return e.code == code
        }
    }

    @Test func gitHubPermissionAndScopeAreChecked() async {
        let (c, r) = gitHub()
        r.on(view, stderr: "HTTP 403: Resource not accessible", exit: 1)
        await #expect { _ = try await c.refinementCard(issue) } throws: { if case .notPermitted? = $0 as? WorkError { true } else { false } }
        var other = issue
        other.scope = "--web"
        let count = r.calls.count
        await #expect(throws: WorkError.self) { _ = try await c.refinementCard(other) }
        #expect(r.calls.count == count)
    }

    // MARK: Azure

    func azure(_ fields: String, comments: String = #"{"totalCount":0,"comments":[]}"#, relations: String = "[]") async -> (AzureDevOpsConnector, FakeHTTPClient) {
        let (c, http) = await Azure().make()
        http.on(Self.item, body: #"{"id":482,"rev":7,"fields":{"System.TeamProject":"Projeto","System.Title":"Atual","System.State":"Active","System.WorkItemType":"Bug"\#(fields)},"relations":\#(relations)}"#)
        http.on(Self.comments, body: comments)
        return (c, http)
    }

    @Test func readsTheCardWithItsOwnCriteria() async throws {
        let (c, _) = await azure(#","System.Description":"<div>Texto</div>","Microsoft.VSTS.Common.AcceptanceCriteria":"<ul><li>Um</li></ul>""#,
            comments: #"{"totalCount":60,"comments":[{"text":"<div>Novo</div>","createdBy":{"displayName":"Ana"},"createdDate":"2026-12-02T10:00:00.12Z"}]}"#,
            relations: #"[{"rel":"AttachedFile","url":"https://dev.azure.com/exemplo/_apis/wit/attachments/1","attributes":{"name":"tela.png","resourceSize":2048}},{"rel":"System.LinkTypes.Related","url":"x"}]"#)
        let read = try await c.refinementCard(card)
        #expect(read.text == "Texto")
        #expect(read.criteria == "• Um")
        #expect(read.type == "Bug")
        #expect(read.state == "Active")
        #expect(read.version == "7")
        #expect(read.comments.map(\.text) == ["Novo"])
        #expect(read.totalComments == 60)
        #expect(read.limited().limits.omittedComments == 59)
        #expect(read.attachments == [.init(name: "tela.png", type: nil, size: 2048)])
    }

    @Test func azureFallsBackToTheReproSteps() async throws {
        let (c, _) = await azure(#","Microsoft.VSTS.TCM.ReproSteps":"<p>Abrir</p>""#)
        #expect(try await c.refinementCard(card).text == "Abrir")
        let (empty, _) = await azure("")
        #expect(try await empty.refinementCard(card).text.isEmpty)
    }

    @Test func azureCommentsMayFailAlone() async throws {
        let (c, http) = await azure("")
        http.on(Self.comments, status: 500, body: "{}")
        #expect(try await c.refinementCard(card).limits.commentsUnavailable)
    }

    @Test(arguments: [(404, "azure-not-found"), (500, "azure-error"), (403, "permissão")])
    func azureFailuresAreDistinct(_ status: Int, _ expected: String) async {
        let (c, http) = await azure("")
        http.on(Self.item, status: status, body: "{}")
        await #expect { _ = try await c.refinementCard(card) } throws: { error in
            switch error as? WorkError {
            case .failed(let e)?: e.code == expected
            case .notPermitted?: expected == "permissão"
            default: false
            }
        }
    }

    /// A credencial só sai para a organização conectada, qualquer que seja o link do card.
    @Test func theCredentialGoesOnlyToTheConnectedOrganization() async throws {
        let (c, http) = await azure("")
        var other = card
        other.link = URL(string: "https://outro.exemplo.test/_workitems/edit/482")
        _ = try await c.refinementCard(other)
        #expect(http.requests.allSatisfy { $0.url?.host == "dev.azure.com" && $0.url?.absoluteString.hasPrefix(Azure.org) == true })
        other.scope = "../outra"
        await #expect(throws: WorkError.self) { _ = try await c.refinementCard(other) }
    }
}
