import AppKit
import Testing
import Domain
import Application

/// O PAT vai do campo para o armazenamento de segredos, sem passar pelas preferências.
@MainActor
@Suite("Configurações: PAT do Azure DevOps")
struct ConnectorSecretTests {
    static let azure = ConnectorID("azure-devops")
    static let values = ["organization": "https://dev.azure.com/exemplo", "project": "Projeto", "pat": "pat-ficticio"]

    func make() async -> AppModel {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mw-unit-\(UUID().uuidString)")
        let model = AppModel(options: LaunchOptions(uiTesting: true, simulated: true, storeDirectory: folder, simulatedAzure: true))
        await model.start()
        return model
    }

    func secrets(_ model: AppModel) -> (any ConnectorSecretsConfigurable)? {
        model.composition.port(Self.azure, (any ConnectorSecretsConfigurable).self)
    }

    @Test("organização, projeto e PAT aplicados juntos deixam o conector pronto para conectar")
    func applyThenConnect() async throws {
        let model = await make()
        #expect(await model.applyConnectorConfiguration(Self.azure, Self.values))
        #expect(await secrets(model)?.hasSecret("pat") == true)
        await model.connectors.run(.connect, on: Self.azure)
        #expect(model.connectors.states[Self.azure]?.details?.account == "pessoa@exemplo.test")
    }

    @Test("o PAT não entra nas preferências nem no que é salvo em disco")
    func secretIsNotPersisted() async throws {
        let model = await make()
        await model.applyConnectorConfiguration(Self.azure, Self.values)
        await model.setConnectorSetting(Self.azure, key: "pat", value: "pat-ficticio")
        #expect(model.preferences.connectorSettings[Self.azure.rawValue] == ["organization": "https://dev.azure.com/exemplo", "project": "Projeto"])
        let json = String(decoding: try JSONEncoder().encode(model.preferences), as: UTF8.self)
        #expect(!json.contains("pat-ficticio"))
    }

    @Test("sem organização, o PAT é recusado com aviso")
    func refusedSecretShowsAToast() async {
        let model = await make()
        #expect(await !model.applyConnectorConfiguration(Self.azure, ["pat": "pat-ficticio"]))
        #expect(model.toast?.contains("organização") == true)
    }

    @Test("campo de PAT vazio mantém o valor salvo")
    func emptySecretKeepsTheStoredOne() async {
        let model = await make()
        await model.applyConnectorConfiguration(Self.azure, Self.values)
        await model.applyConnectorConfiguration(Self.azure, ["project": "Outro", "pat": ""])
        #expect(await secrets(model)?.hasSecret("pat") == true)
    }
}
