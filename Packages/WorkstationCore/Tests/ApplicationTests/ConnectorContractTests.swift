import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

@Suite("Contrato dos conectores e trilho")
struct ConnectorContractTests {
    func contribution(_ id: String, _ title: String, capability: Capability? = nil) -> RailContribution {
        RailContribution(id: id, title: title, symbol: "folder", requiredCapability: capability)
    }

    @Test func registryRejectsDuplicateConnectorIDs() {
        let a = FakeConnector(id: "github", displayName: "GitHub")
        let b = FakeConnector(id: "github", displayName: "Outro")
        #expect(throws: ContractViolation.duplicateConnectorID(ConnectorID("github"))) {
            try ConnectorRegistry([a, b])
        }
    }

    @Test func registryRejectsDuplicateContributionIDs() {
        let a = FakeConnector(id: "a", displayName: "A", navigation: .contributions([contribution("x", "X")]))
        let b = FakeConnector(id: "b", displayName: "B", navigation: .contributions([contribution("x", "Y")]))
        #expect(throws: ContractViolation.duplicateContributionID("x")) { try ConnectorRegistry([a, b]) }
    }

    @Test func registryRequiresDisplayNameAndAccessibleTitles() {
        let noName = FakeConnector(id: "a", displayName: "  ")
        #expect(throws: ContractViolation.missingDisplayName(ConnectorID("a"))) { try ConnectorRegistry([noName]) }
        let noTitle = FakeConnector(id: "b", displayName: "B", navigation: .contributions([contribution("b.main", "")]))
        #expect(throws: ContractViolation.missingContributionTitle("b.main")) { try ConnectorRegistry([noTitle]) }
    }

    @Test func zeroContributionsKeepsOnlyNativeItems() {
        let codex = FakeConnector(id: "codex", displayName: "Codex (OpenAI)", navigation: .none)
        let items = RailComposer.compose(descriptors: [codex.descriptor], states: [codex.descriptor.id: .ready(.init())],
                                         enabled: [codex.descriptor.id])
        #expect(items.map(\.title) == ["Dashboard", "Agentes", "Entrada", "Git", "Uso", "Configurações"])
    }

    @Test func oneAndManyContributionsAppearInOrderBetweenNativeItems() {
        let gh = FakeConnector(id: "github", displayName: "GitHub", navigation: .contributions([contribution("github.main", "GitHub")]))
        let ado = FakeConnector(id: "azure-devops", displayName: "Azure DevOps", navigation: .contributions([
            contribution("ado.boards", "Azure Boards"), contribution("ado.repos", "Azure Repos"), contribution("ado.pipelines", "Pipelines"),
        ]))
        let states: [ConnectorID: ConnectionState] = [gh.descriptor.id: .ready(.init()), ado.descriptor.id: .ready(.init())]
        let items = RailComposer.compose(descriptors: [ado.descriptor, gh.descriptor], states: states,
                                         enabled: [gh.descriptor.id, ado.descriptor.id])
        #expect(items.map(\.title) == ["Dashboard", "Agentes", "Entrada", "Git", "Azure Boards", "Azure Repos", "Pipelines", "GitHub", "Uso", "Configurações"])
        #expect(Set(items.map(\.id)).count == items.count)
    }

    @Test func contributionsRequireEnabledAndEstablishedConnection() {
        let gh = FakeConnector(id: "github", displayName: "GitHub", navigation: .contributions([contribution("github.main", "GitHub")]))
        let id = gh.descriptor.id
        #expect(RailComposer.compose(descriptors: [gh.descriptor], states: [id: .ready(.init())], enabled: []).count == 6)
        #expect(RailComposer.compose(descriptors: [gh.descriptor], states: [id: .loginRequired], enabled: [id]).count == 6)
        let offline = RailComposer.compose(descriptors: [gh.descriptor], states: [id: .offline(lastSync: nil)], enabled: [id])
        #expect(offline.count == 7)
        #expect(offline.first { $0.id == "github.main" }?.isOffline == true)
    }

    @Test func contributionHiddenWhenRequiredCapabilityAbsent() {
        let ado = FakeConnector(id: "azure-devops", displayName: "Azure DevOps", navigation: .contributions([
            contribution("ado.boards", "Azure Boards", capability: .workItems),
            contribution("ado.pipelines", "Pipelines", capability: .automations),
        ]))
        let id = ado.descriptor.id
        let items = RailComposer.compose(descriptors: [ado.descriptor], states: [id: .ready(.init())], enabled: [id],
                                         capabilities: [id: [.workItems: .available, .automations: .absent]])
        #expect(items.map(\.title).contains("Azure Boards"))
        #expect(!items.map(\.title).contains("Pipelines"))
    }

    @Test func disconnectRemovesContributionAndFallsBackToAgents() {
        let gh = FakeConnector(id: "github", displayName: "GitHub", navigation: .contributions([contribution("github.main", "GitHub")]))
        let route = Destination.contributed(connector: gh.descriptor.id, contribution: "github.main")
        let after = RailComposer.compose(descriptors: [gh.descriptor], states: [gh.descriptor.id: .disconnected], enabled: [gh.descriptor.id])
        #expect(RailComposer.resolve(route: route, in: after) == .agents)
        #expect(RailComposer.resolve(route: .inbox, in: after) == .inbox)
    }

    @Test func everyRailItemHasAccessibleTitleAndSymbol() {
        let gh = FakeConnector(id: "github", displayName: "GitHub", navigation: .contributions([contribution("github.main", "GitHub")]))
        let items = RailComposer.compose(descriptors: [gh.descriptor], states: [gh.descriptor.id: .ready(.init())], enabled: [gh.descriptor.id])
        for item in items {
            #expect(!item.title.isEmpty)
            #expect(!item.symbol.isEmpty)
        }
    }

    @Test func connectorsControllerScopesFailureToAffectedConnector() async {
        let good = FakeConnector(id: "good", displayName: "Bom", initialState: .ready(.init()))
        let bad = FakeConnector(id: "bad", displayName: "Ruim", initialState: .ready(.init()))
        bad.nextTestResult = .error(NormalizedError(code: "boom", message: "Falhou"))
        let controller = await ConnectorsController(registry: try! ConnectorRegistry([good, bad]), enabled: [good.descriptor.id, bad.descriptor.id])
        await controller.refreshAll()
        await controller.testConnection(bad.descriptor.id)
        let states = await controller.states
        #expect(states[good.descriptor.id]?.isEstablished == true)
        if case .error = states[bad.descriptor.id] {} else { Issue.record("esperava erro no conector afetado") }
    }

    @Test func disablingConnectorRemovesItsRouteFromController() async {
        let gh = FakeConnector(id: "github", displayName: "GitHub", navigation: .contributions([contribution("github.main", "GitHub")]),
                               initialState: .ready(.init()))
        let controller = await ConnectorsController(registry: try! ConnectorRegistry([gh]), enabled: [gh.descriptor.id])
        await controller.refreshAll()
        await controller.navigate(to: .contributed(connector: gh.descriptor.id, contribution: "github.main"))
        await controller.disconnect(gh.descriptor.id)
        #expect(await controller.destination == .agents)
        #expect(await controller.railItems.count == 6)
    }
}
