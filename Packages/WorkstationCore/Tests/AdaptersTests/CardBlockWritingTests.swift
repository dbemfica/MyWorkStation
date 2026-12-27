import Foundation
import Testing
import Domain
import Application
@testable import Adapters

@Suite("Gravação do bloco no card")
struct CardBlockWritingTests {
    typealias Azure = AzureDevOpsConnectorTests
    let reading = RefinementCardReadingTests()
    var issue: RefinementCardReference { reading.issue }
    var card: RefinementCardReference { reading.card }

    // MARK: GitHub

    func gitHub(body: String = "Corpo", isPrivate: Bool = false) -> (GitHubConnector, RecordingCommandRunner) {
        let (c, r, _) = GitHubConnectorTests().make()
        answer(r, body: body)
        r.on(["repo", "view", "exemplo/app", "--json", "isPrivate"], stdout: #"{"isPrivate":\#(isPrivate)}"#)
        return (c, r)
    }

    func answer(_ r: RecordingCommandRunner, body: String, updated: String = "2026-12-01T10:00:00Z") {
        r.on(["issue", "view", "7", "-R", "exemplo/app", "--json", GitHubConnector.issueFields + ",body"],
             stdout: #"{"number":7,"title":"Atual","state":"OPEN","labels":[{"name":"bug","color":"888888"}],"updatedAt":"\#(updated)","url":"https://github.com/exemplo/app/issues/7","body":"\#(body)"}"#)
    }

    func edits(_ r: RecordingCommandRunner) -> [[String]] { r.calls.filter { $0.starts(with: ["issue", "edit"]) } }

    @Test func gitHubWritesOnlyTheBody() async throws {
        let (c, r) = gitHub()
        r.on(["issue", "edit", "7", "-R", "exemplo/app", "--body", "Corpo novo"], stdout: "")
        let source = try await c.cardSource(issue)
        #expect(source.original == "Corpo")
        #expect(source.format == .markdown)
        #expect(source.isPublic == true)
        try await c.write("Corpo novo", to: source)
        #expect(edits(r) == [["issue", "edit", "7", "-R", "exemplo/app", "--body", "Corpo novo"]])
    }

    @Test func gitHubRefusesWhenTheBodyChanged() async throws {
        let (c, r) = gitHub()
        let source = try await c.cardSource(issue)
        answer(r, body: "Outro")
        await #expect(throws: WorkError.conflict) { try await c.write("Corpo novo", to: source) }
        #expect(edits(r).isEmpty)
    }

    @Test func unknownVisibilityIsNotAnError() async throws {
        let (c, r) = gitHub()
        r.on(["repo", "view", "exemplo/app", "--json", "isPrivate"], stderr: "HTTP 502", exit: 1)
        #expect(try await c.cardSource(issue).isPublic == nil)
        #expect(try await gitHub(isPrivate: true).0.cardSource(issue).isPublic == false)
    }

    @Test func gitHubReadingIgnoresTheBlock() async throws {
        let text = try CardBlock.writing("Bloco", into: "Corpo", format: .markdown).replacingOccurrences(of: "\n", with: "\\n")
        #expect(try await reading.gitHub(body: text).0.refinementCard(issue).text == "Corpo")
    }

    // MARK: Azure

    static let item = Azure.api + "/wit/workitems/482?" + Azure.version

    func azure(_ fields: String, formats: String = "{}", type: String = "Bug") async -> (AzureDevOpsConnector, FakeHTTPClient) {
        let (c, http) = await Azure().make()
        http.on(Self.item, body: #"{"id":482,"rev":7,"fields":{"System.TeamProject":"Projeto","System.Title":"Atual","System.State":"Active","System.WorkItemType":"\#(type)"\#(fields)},"multilineFieldsFormat":\#(formats)}"#)
        http.on(Self.item, method: "PATCH", body: #"{"id":482,"rev":8,"fields":{}}"#)
        return (c, http)
    }

    @Test func azureKeepsTheOriginalHtmlInTheSameField() async throws {
        let (c, http) = await azure(#","Microsoft.VSTS.TCM.ReproSteps":"<div>Abrir &amp; <b>ver</b></div>""#)
        let source = try await c.cardSource(card)
        #expect(source.original == "<div>Abrir &amp; <b>ver</b></div>")
        #expect(source.format == .html)
        #expect(source.isPublic == nil)
        let text = try CardBlock.writing("- RF-001", into: source.original, format: source.format)
        try await c.write(text, to: source)
        let sent = Azure().sent(http, "PATCH")
        #expect(sent.count == 1)
        #expect(sent.first?.value(forHTTPHeaderField: "Content-Type") == "application/json-patch+json")
        #expect(try Azure().body(sent.first) == [["op": "test", "path": "/rev", "value": 7],
                                                 ["op": "add", "path": "/fields/Microsoft.VSTS.TCM.ReproSteps", "value": .string(text)]])
    }

    @Test(arguments: [("Bug", "Microsoft.VSTS.TCM.ReproSteps"), ("Task", "System.Description")])
    func emptyAzureCardUsesTheFieldShownByItsType(_ type: String, _ field: String) async throws {
        #expect(try await azure("", type: type).0.cardSource(card).field == field)
    }

    /// Um campo que já é Markdown continua Markdown; os outros não são convertidos.
    @Test func azureFollowsTheFieldFormat() async throws {
        let (c, http) = await azure(#","System.Description":"Texto""#, formats: #"{"system.description":"markdown"}"#)
        let source = try await c.cardSource(card)
        #expect(source.format == .visibleMarkdown)
        try await c.write("Novo", to: source)
        let patch = try Azure().body(Azure().sent(http, "PATCH").first).array
        #expect(patch?.compactMap { $0["path"]?.string } == ["/rev", "/fields/System.Description"])
    }

    @Test func azureConflictAndPermissionAreDistinct() async throws {
        let (c, http) = await azure(#","System.Description":"Texto""#)
        let source = try await c.cardSource(card)
        http.on(Self.item, method: "PATCH", status: 412, body: "{}")
        await #expect(throws: WorkError.conflict) { try await c.write("Novo", to: source) }
        http.on(Self.item, method: "PATCH", status: 403, body: "{}")
        await #expect { try await c.write("Novo", to: source) } throws: { if case .notPermitted? = $0 as? WorkError { true } else { false } }
    }

    @Test func azureReadingIgnoresTheBlock() async throws {
        let html = try CardBlock.writing("- RF-001", into: "<div>Texto</div>", format: .html).replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
        #expect(try await reading.azure(#","System.Description":"\#(html)""#).0.refinementCard(card).text == "Texto")
    }

    @Test func theDestinationIsCheckedBeforeTheCredential() async throws {
        let (c, http) = await azure("")
        var other = card
        other.scope = "../outra"
        let count = http.requests.count
        await #expect(throws: WorkError.self) { _ = try await c.cardSource(other) }
        #expect(http.requests.count == count)
    }
}
