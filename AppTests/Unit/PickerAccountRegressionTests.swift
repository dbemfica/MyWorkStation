import Testing
import Domain
import Application

@MainActor
@Suite
struct PickerAccountRegressionTests {
    @Test func picker() {
        let id = ConnectorID("agente")
        let extra = AccountID("extra")
        var entry = ModelDescriptor(id: "especial", providerID: id, displayName: "Especial", vendor: "V", efforts: [], defaultEffort: nil, speeds: [])
        entry.accountID = extra
        let picker = ModelPickerCatalog(catalog: [entry], favorites: ["especial"], account: { _ in .main })
        #expect(picker.models(query: "especial", filter: .agent(id), selectedAccount: extra).count == 1)
        #expect(picker.models(query: "", filter: .favorites, selectedAccount: extra, selectedProvider: id).count == 1)
    }
}
