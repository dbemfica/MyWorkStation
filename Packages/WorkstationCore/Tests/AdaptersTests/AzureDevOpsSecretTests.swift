import Foundation
import Testing
import Domain
import Application
import TestSupport
@testable import Adapters

@Suite("Azure DevOps: PAT no armazenamento de segredos")
struct AzureDevOpsSecretTests {
    static let org = "https://dev.azure.com/exemplo"

    func make(_ store: InMemorySecretStore = InMemorySecretStore(), org: String = Self.org) async -> (AzureDevOpsConnector, InMemorySecretStore) {
        let connector = AzureDevOpsConnector(http: FakeHTTPClient(), secrets: store)
        await connector.apply(configuration: ["organization": org, "project": "Projeto"])
        return (connector, store)
    }

    @Test func patFieldIsSecretAndThereIsNoExecutableField() async {
        let fields = await make().0.configurationFields
        #expect(fields.map(\.key) == ["organization", "project", "pat"])
        #expect(fields.last?.kind == .secret)
    }

    @Test func patIsBoundToTheOrganization() async throws {
        let (c, store) = await make()
        try await c.setSecret("  pat-ficticio\n", for: "pat")
        #expect(await c.hasSecret("pat"))
        #expect(try store.read(account: Self.org) == "pat-ficticio")
        await c.apply(configuration: ["organization": "https://dev.azure.com/outra", "project": "Projeto"])
        #expect(await !c.hasSecret("pat"))
        await c.apply(configuration: ["organization": Self.org, "project": "Projeto"])
        #expect(await c.hasSecret("pat"))
    }

    @Test func patNeedsAValidOrganization() async {
        let (c, store) = await make(org: "")
        await #expect(throws: WorkError.self) { try await c.setSecret("pat-ficticio", for: "pat") }
        #expect(store.accounts.isEmpty)
    }

    @Test func disconnectDeletesOnlyThisOrganizationsPAT() async throws {
        let store = InMemorySecretStore(["https://dev.azure.com/outra": "outro"])
        let (c, _) = await make(store)
        try await c.setSecret("pat-ficticio", for: "pat")
        #expect(await c.disconnect() == .disconnected)
        #expect(store.accounts == ["https://dev.azure.com/outra"])
    }

    @Test func basicCredentialIsRedacted() {
        let text = DiagnosticRedactor.redact("Authorization: Basic OnBhdC1maWN0aWNpbw==")
        #expect(!text.contains("OnBhdC1maWN0aWNpbw"))
    }
}
