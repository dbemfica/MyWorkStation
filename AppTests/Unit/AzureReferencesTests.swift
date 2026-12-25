import AppKit
import Testing
import Domain
import Application

@MainActor
@Suite("Menu # com o Azure DevOps")
struct AzureReferencesTests {
    private func make() async throws -> (AppModel, SessionID) {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mw-unit-\(UUID().uuidString)")
        let model = AppModel(options: LaunchOptions(uiTesting: true, simulated: true, storeDirectory: folder, simulatedAzure: true))
        await model.start()
        await model.connectors.run(.connect, on: AppModel.gitHubID)
        #expect(await model.applyConnectorConfiguration(AppModel.azureID, ["organization": "https://dev.azure.com/exemplo", "pat": "pat-ficticio"]))
        await model.connectors.run(.connect, on: AppModel.azureID)
        return (model, try #require(model.sessions.selectedSessionID))
    }

    @Test("junta as duas fontes e deixa de mostrar o Azure ao desconectar")
    func sources() async throws {
        let (model, id) = try await make()
        model.showReferences("", in: "/projeto-sintetico", for: id)
        try await TestModel.waitUntil("as duas fontes") {
            let sources = Set(model.referenceMenu(for: id, query: "")?.items.map(\.source) ?? [])
            return sources == [AppModel.gitHubID, AppModel.azureID]
        }
        await model.connectors.disconnect(AppModel.azureID)
        #expect(model.referenceMenu(for: id, query: "")?.hasAzure == false)
        #expect(model.referenceMenu(for: id, query: "")?.items.allSatisfy { $0.source == AppModel.gitHubID } == true)
        model.closeReferences(for: id)
        #expect(model.referenceMenu(for: id, query: "") == nil)
    }

    @Test("citar um card cria um item de trabalho no contexto, com projeto e link")
    func contextItem() async throws {
        let (model, id) = try await make()
        let url = URL(string: "https://dev.azure.com/exemplo/Loja/_workitems/edit/482")
        model.addReference(RepositoryReference(kind: .workItem, number: 482, title: "Carrinho", repository: "Loja", state: .open, url: url,
                                               source: AppModel.azureID), to: id)
        let context = try #require(model.sessions.session(id)?.context.first)
        #expect(context.kind == .workItem)
        #expect(context.source == AppModel.azureID)
        #expect(context.title == "#482 Carrinho")
        #expect(context.scope == "Loja")
        #expect(context.externalID == url?.absoluteString)
    }
}
