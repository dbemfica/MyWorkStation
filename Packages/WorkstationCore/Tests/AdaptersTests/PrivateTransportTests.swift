import Testing
@testable import Adapters

@Suite("Valores opacos nos detalhes da integração")
struct PrivateTransportTests {
    @Test func privateURLPathsAndInlineCommands() {
        let url = "https://exemplo.test/segredo"
        let command = "node --auth=https://exemplo.test/segredo"
        for label in [LocalToolsSource.transport(url: url, type: nil, command: nil, args: []),
                      LocalToolsSource.transport(url: nil, type: nil, command: command, args: [])] {
            #expect(!label.contains("segredo"))
        }
    }

    @Test func diagnosticsHideQuotedSecrets() {
        #expect(DiagnosticRedactor.redact(#"password="valor secreto" status=400"#) == "password=[oculto] status=400")
    }
}
