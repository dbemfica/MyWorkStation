import AppKit
import Testing
import Application
import Adapters

@MainActor
@Suite("Persistência de credenciais")
struct CredentialPersistenceTests {
    @Test("o PAT fica no armazenamento de segredos e fora do estado gravado")
    func azurePATStaysOutOfStateFile() async throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("mw-credential-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = JSONStateStore(directory: directory)
        let model = AppModel(options: LaunchOptions(uiTesting: true, simulated: true,
                                                  storeDirectory: directory, simulatedAzure: true))
        let id = AppModel.azureID
        let settings = ["organization": "https://dev.azure.com/exemplo", "project": "Projeto"]
        let syntheticPAT = "credencial-ficticia-\(UUID().uuidString)"

        await model.start()
        var configuration = settings
        configuration["pat"] = syntheticPAT
        let accepted = await model.applyConnectorConfiguration(id, configuration)
        try #require(accepted)
        let secretStore = try #require(model.composition.port(id, (any ConnectorSecretsConfigurable).self))
        let hasStoredPAT = await secretStore.hasSecret("pat")
        #expect(hasStoredPAT)

        try #require(await model.saver.drain())
        let persisted = try String(contentsOf: store.fileURL, encoding: .utf8)
        let containsPAT = persisted.contains(syntheticPAT)
        #expect(!containsPAT)
        guard case .loaded(let state) = store.load() else {
            Issue.record("O estado salvo precisa ser legível.")
            return
        }
        let safeSettingsOnly = state.preferences.connectorSettings[id.rawValue] == settings
        #expect(safeSettingsOnly)
    }
}
