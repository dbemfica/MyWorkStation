import AppKit
import Testing
import Domain
import Application

@MainActor
@Suite("Detalhes do item do Azure")
struct OpenWorkItemTests {
    private let item = WorkItem(number: 1, title: "Corrigir carrinho", scope: "Loja", kind: "Bug", state: "New", isOpen: true, revision: 1)

    private func make() async -> AppModel {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mw-unit-\(UUID().uuidString)")
        let model = AppModel(options: LaunchOptions(uiTesting: true, simulated: true, storeDirectory: folder, simulatedAzure: true))
        await model.start()
        await model.applyConnectorConfiguration(AppModel.azureID, ["organization": "https://dev.azure.com/exemplo", "pat": "pat-ficticio"])
        await model.connectors.run(.connect, on: AppModel.azureID)
        return model
    }

    @Test("abrir lê descrição, iteração e estado atuais")
    func loads() async {
        let model = await make()
        let open = OpenWorkItem(item: item, states: ["New", "Active", "Resolved", "Closed"])
        await model.loadDetail(of: open, on: AppModel.azureID)
        #expect(open.detail?.iteration == "Sprint 12")
        #expect(open.detail?.description?.hasPrefix("O carrinho perde") == true)
        #expect(open.item.revision == 2)
        #expect(open.state == "Active")
        #expect(!open.hasChange)
    }

    @Test("a leitura não desfaz o estado que a pessoa já escolheu")
    func keepsTheChoice() async {
        let model = await make()
        let open = OpenWorkItem(item: item, states: ["New", "Active", "Resolved", "Closed"])
        open.state = "Resolved"
        await model.loadDetail(of: open, on: AppModel.azureID)
        #expect(open.state == "Resolved")
        #expect(open.hasChange)
    }

    @Test("estado que o processo não listou continua disponível")
    func keepsUnlistedState() {
        #expect(OpenWorkItem(item: item, states: []).states == ["New"])
    }

    @Test("salvar fecha os detalhes e pede confirmação com o valor atual e o novo")
    func saveAsksForConfirmation() async {
        let model = await make()
        let open = OpenWorkItem(item: item, states: ["New", "Active"])
        model.openWorkItem = open
        model.saveOpenWorkItem(on: AppModel.azureID)
        #expect(model.operations.awaitingConfirmation == nil)
        #expect(model.openWorkItem != nil)
        open.state = "Active"
        model.saveOpenWorkItem(on: AppModel.azureID)
        #expect(model.openWorkItem == nil)
        #expect(model.operations.awaitingConfirmation?.title == "Mudar #1 de New para Active")
        #expect(model.operations.awaitingConfirmation?.account == "pessoa@exemplo.test")
    }

    @Test("a lista chega com a fase de cada estado, que define a cor do selo")
    func boardHasPhases() async throws {
        let model = await make()
        let board = try await model.loadBoard(on: AppModel.azureID, onlyAssigned: true)
        #expect(board.items.map { board.phase(of: $0) } == [.inProgress, .proposed])
    }
}
