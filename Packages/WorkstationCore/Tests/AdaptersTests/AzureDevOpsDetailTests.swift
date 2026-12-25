import Testing
import Foundation
import Domain
import Application
@testable import Adapters

@Suite("Detalhes do item no Azure Boards")
struct AzureDevOpsDetailTests {
    typealias Base = AzureDevOpsConnectorTests
    let item = WorkItem(number: 482, title: "Antigo", scope: "Projeto", kind: "Bug", state: "New", isOpen: true, revision: 6)

    private func detail(_ fields: String) async throws -> WorkItemDetail {
        let (c, http) = await Base().make()
        http.on(Base.item482, body: #"{"id":482,"rev":7,"fields":{"System.Title":"Atual","System.State":"Active","System.WorkItemType":"Bug",\#(fields)}}"#)
        return try await c.detail(of: item)
    }

    @Test func readsDescriptionIterationAndCurrentRevision() async throws {
        let d = try await detail(#""System.Description":"<div>Primeira &amp; única</div><ul><li>Um</li><li>Dois</li></ul>","System.IterationPath":"Projeto\\Entrega\\Sprint 12""#)
        #expect(d.description == "Primeira & única\n• Um\n• Dois")
        #expect(d.iterationPath == "Projeto\\Entrega\\Sprint 12")
        #expect(d.iteration == "Sprint 12")
        #expect(d.item.title == "Atual")
        #expect(d.item.state == "Active")
        #expect(d.item.revision == 7)
    }

    @Test func bugWithoutDescriptionShowsReproSteps() async throws {
        let d = try await detail(#""System.Description":"<div><br></div>","Microsoft.VSTS.TCM.ReproSteps":"<p>Abrir a tela</p>""#)
        #expect(d.description == "Abrir a tela")
        #expect(d.iteration == nil)
    }

    @Test func plainTextDescriptionIsKept() async throws {
        #expect(try await detail(#""System.Description":"se a < b e c > d""#).description == "se a < b e c > d")
    }

    @Test func itemWithoutTextHasNoDescription() async throws {
        #expect(try await detail(#""System.Tags":"x""#).description == nil)
    }

    @Test func failureIsReported() async {
        let (c, http) = await Base().make()
        http.on(Base.item482, status: 404, body: #"{"message":"TF401232"}"#)
        await #expect(throws: WorkError.self) { try await c.detail(of: item) }
    }

    @Test func phasesComeFromTheCategoriesWithoutAnotherRequest() async throws {
        let (c, http) = await Base().make()
        Base().stateResponses(http)
        _ = try await c.states(scope: "Projeto", kind: "Bug")
        let before = http.requests.count
        #expect(try await c.statePhases(scope: "Projeto", kind: "Bug")
                == ["New": .proposed, "Active": .inProgress, "Resolved": .resolved, "Closed": .completed])
        #expect(http.requests.count == before)
    }
}
