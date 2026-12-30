import Foundation
import Testing
@testable import Application

@Suite("Idioma da interface")
struct InterfaceLanguageTests {
    @Test("segue a matriz de precedência", arguments: [
        (["pt-BR"], InterfaceLanguage.system, EffectiveLanguage.portuguese),
        (["pt-PT", "en-US"], .system, .portuguese),
        (["en-GB", "pt-BR"], .system, .english),
        (["es-ES", "pt-PT", "en-US"], .system, .portuguese),
        (["fr-FR", "en-CA"], .system, .english),
        (["es-ES"], .system, .english),
        ([], .system, .english),
        (["pt-BR"], .english, .english),
        (["en-US"], .portuguese, .portuguese),
    ])
    func precedence(preferred: [String], choice: InterfaceLanguage, expected: EffectiveLanguage) {
        #expect(EffectiveLanguage.resolve(choice: choice, preferred: preferred) == expected)
    }

    @Test("normaliza caixa e separadores e ignora entradas inválidas", arguments: [
        (["PT_br"], EffectiveLanguage.portuguese),
        (["EN"], .english),
        (["pt"], .portuguese),
        (["pt-Latn-BR", "en"], .portuguese),
        (["en_US@rg=brzzzz", "pt"], .english),
        ([" pt-BR "], .portuguese),
        (["", "-", "_BR", "123", "pt-BR"], .portuguese),
        // Um idioma que só começa com as mesmas letras não é português nem inglês.
        (["pth-TH", "enm", "pt"], .portuguese),
        // A região sozinha não decide.
        (["es-BR", "fr-US"], .english),
    ])
    func normalization(preferred: [String], expected: EffectiveLanguage) {
        #expect(EffectiveLanguage.resolve(choice: .system, preferred: preferred) == expected)
    }

    private func decode(_ json: String) throws -> Preferences {
        try JSONDecoder().decode(Preferences.self, from: Data(json.utf8))
    }

    @Test("estado antigo, nulo ou inválido usa o sistema e preserva o resto", arguments: [
        "", #""interfaceLanguage":null,"#, #""interfaceLanguage":"fr-FR","#, #""interfaceLanguage":"","#,
        #""interfaceLanguage":7,"#, #""interfaceLanguage":{"a":1},"#,
    ])
    func tolerantDecoding(field: String) throws {
        let preferences = try decode("{\(field)\"dictationLocale\":\"en-US\",\"sidebarWidth\":250}")
        #expect(preferences.interfaceLanguage == .system)
        #expect(preferences.dictationLocale == "en-US")
        #expect(preferences.sidebarWidth == 250)
    }

    @Test("grava só a escolha, com os códigos do contrato", arguments: [
        (InterfaceLanguage.system, "system"), (.portuguese, "pt-BR"), (.english, "en-US"),
    ])
    func roundTrip(choice: InterfaceLanguage, code: String) throws {
        var preferences = Preferences()
        #expect(preferences.interfaceLanguage == .system)
        preferences.interfaceLanguage = choice
        let data = try JSONEncoder().encode(preferences)
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["interfaceLanguage"] as? String == code)
        #expect(try JSONDecoder().decode(Preferences.self, from: data) == preferences)
    }
}
