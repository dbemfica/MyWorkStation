import Testing
@testable import Application
import TestSupport

@Suite("Ditado em Configurações")
@MainActor
struct DictationSettingsTests {
    @Test func reportsAvailabilityPerLanguageAndPreparesModel() async {
        let speech = FakeSpeechRecognizer()
        speech.availability = ["pt-BR": .ready, "en-US": .modelNotInstalled]
        let c = DictationController(speech: speech) { _, _ in }
        #expect(await c.availability(localeID: "pt-BR") == .ready)
        #expect(await c.availability(localeID: "en-US") == .modelNotInstalled)
        await c.prepareModel(localeID: "en-US")
        #expect(speech.installed == ["en-US"])
        #expect(await c.availability(localeID: "en-US") == .ready)
    }

    @Test func languageNamesMatchSettings() {
        #expect(DictationLanguages.options.map(\.id) == ["pt-BR", "en-US"])
        #expect(DictationLanguages.name("pt-BR") == "Português (Brasil)")
    }
}
