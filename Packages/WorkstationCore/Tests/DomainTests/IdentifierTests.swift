import Testing
@testable import Domain

@Suite("Identificadores estáveis")
struct IdentifierTests {
    @Test func connectorIDIsIndependentOfDisplayName() {
        let a = ConnectorID("github")
        let b = ConnectorID("github")
        #expect(a == b)
        #expect(a.rawValue == "github")
    }

    @Test func sessionIDsAreUnique() {
        #expect(SessionID() != SessionID())
    }
}
