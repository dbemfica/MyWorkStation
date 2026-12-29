import Testing
import Domain
import Application

@MainActor
@Suite
struct PickerBudgetRegressionTests {
    @Test func picker() {
        let id = ConnectorID("agente")
        let extra = AccountID("extra")
        var entry = ModelDescriptor(id: "especial", providerID: id, displayName: "Especial", vendor: "V", efforts: [], defaultEffort: nil, speeds: [])
        entry.accountID = extra
        var calls = 0
        let picker = ModelPickerCatalog(catalog: Array(repeating: entry, count: 500), favorites: ["especial"],
                                        account: { _ in calls += 1; return extra })
        #expect(picker.models(query: "especial", filter: .favorites, selectedAccount: nil).count == 500)
        #expect(calls == 1)
        calls = 0
        #expect(picker.models(query: "", filter: .favorites, selectedAccount: nil).count == 1)
        #expect(calls == 1)
    }
}
