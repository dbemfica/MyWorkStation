import Testing
@testable import Application

@Suite("Entradas da lista de idiomas do sistema")
struct InterfaceLanguageEntryTests {
    @Test("entrada malformada não ganha da próxima", arguments: ["pt-!", "pt-", "pt--BR", "pt-BRASILEIRO", "pt BR", "pt-ção", "@pt"])
    func invalid(entry: String) {
        #expect(EffectiveLanguage.resolve(choice: .system, preferred: [entry, "en-US"]) == .english)
    }

    @Test("formas válidas continuam aceitas", arguments: ["PT_br", "pt-Latn-BR", "pt_BR@rg=uszzzz", "pt-BR-u-hc-h23"])
    func valid(entry: String) {
        #expect(EffectiveLanguage.resolve(choice: .system, preferred: [entry, "en-US"]) == .portuguese)
    }
}
