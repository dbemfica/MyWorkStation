import Testing
import Domain
@testable import Application

@Suite("Trilho com zero conectores")
struct RailBaselineTests {
    @Test func zeroConnectorsKeepsNativeDestinations() {
        let items = RailComposer.compose(entries: [])
        #expect(items.map(\.destination) == [.dashboard, .agents, .inbox, .git, .usage, .settings])
    }
}

@Suite("Ícone de marca no trilho")
struct RailBrandMarkTests {
    @Test func contributionBrandMarkReachesRailItem() {
        let descriptor = ConnectorDescriptor(
            id: ConnectorID("github"), displayName: "GitHub", summary: "",
            navigation: .contributions([
                RailContribution(id: "github.main", title: "GitHub", symbol: "chevron.left.forwardslash.chevron.right",
                                 brandMark: "GitHubMark"),
            ]),
            declaredCapabilities: [])
        let items = RailComposer.compose(descriptors: [descriptor], states: [descriptor.id: .ready(.init())],
                                         enabled: [descriptor.id])
        #expect(items.first { $0.id == "github.main" }?.brandMark == "GitHubMark")
    }

    @Test func nativeItemsHaveNoBrandMark() {
        #expect(RailComposer.nativeLeading.allSatisfy { $0.brandMark == nil })
    }
}
