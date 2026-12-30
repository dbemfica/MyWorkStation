import AppKit
import SwiftUI
import Synchronization
import Testing
import Domain
import Application

/// Idioma da interface no app: resolução, troca em execução e textos do catálogo, sem depender do Mac em que roda.
@MainActor
@Suite("Idioma da interface no app")
struct InterfaceLanguageTests {
    private static let brazil = Locale(identifier: "pt_BR")

    private func model(_ system: SimulatedSystemLanguage, store: MemoryStore = MemoryStore()) -> AppModel {
        NSApplication.shared.setActivationPolicy(.prohibited)
        return AppModel(options: LaunchOptions(uiTesting: true, simulated: true, store: store, system: system))
    }

    @Test("a mesma chave sai nos dois idiomas")
    func sameKeyInBothLanguages() {
        #expect(UIText(.sessionNew).resolved(in: Locale(identifier: "pt_BR")) == "Nova sessão")
        #expect(UIText(.sessionNew).resolved(in: Locale(identifier: "en_US")) == "New session")
        var environment = EnvironmentValues()
        environment.locale = Locale(identifier: "en_US")
        #expect(Text(UIText(.sessionNew))._resolveText(in: environment) == "New session")
        environment.locale = Locale(identifier: "pt_BR")
        #expect(Text(UIText(.sessionNew))._resolveText(in: environment) == "Nova sessão")
    }

    @Test("sem a tradução, usa o texto fonte da mesma chave")
    func missingTranslationFallsBack() {
        #expect(UIText(.probeMissing).resolved(in: Locale(identifier: "en_US")) == "Só em português")
    }

    @Test("contagens 0, 1 e 2 e parâmetros com caracteres especiais")
    func pluralsAndParameters() {
        func text(_ count: Int, _ locale: String) -> String {
            UIText(.probeCount(count: count, name: "100% {ção} **x** %@")).resolved(in: Locale(identifier: locale))
        }
        #expect(text(0, "pt_BR") == "0 itens em 100% {ção} **x** %@")
        #expect(text(1, "pt_BR") == "1 item em 100% {ção} **x** %@")
        #expect(text(2, "pt_BR") == "2 itens em 100% {ção} **x** %@")
        #expect(text(0, "en_US") == "0 items in 100% {ção} **x** %@")
        #expect(text(1, "en_US") == "1 item in 100% {ção} **x** %@")
        #expect(text(2, "en_US") == "2 items in 100% {ção} **x** %@")
    }

    @Test("conteúdo igual a uma chave continua literal")
    func contentIsNeverLookedUp() {
        #expect(UIText.verbatim("session.new").resolved(in: Locale(identifier: "en_US")) == "session.new")
    }

    @Test("troca as palavras e mantém a região, a ordem da data e as 24 horas")
    func keepsRegion() throws {
        let model = model(SimulatedSystemLanguage(["pt-BR"], region: Self.brazil))
        model.setInterfaceLanguage(.english)
        let locale = model.language.locale
        #expect(locale.language.languageCode == "en")
        #expect(locale.region == "BR")
        #expect(locale.hourCycle == .zeroToTwentyThree)
        #expect(1234.5.formatted(.number.locale(locale)) == "1.234,5")
        let date = try Date("2026-12-30T12:00:00Z", strategy: .iso8601)
        var style = Date.FormatStyle(locale: locale, timeZone: try #require(TimeZone(identifier: "UTC")))
        #expect(date.formatted(style.day().month(.wide)) == "30 December")
        style = Date.FormatStyle(locale: model.language.locale(for: .portuguese), timeZone: style.timeZone)
        #expect(date.formatted(style.day().month(.wide)) == "30 de dezembro")
    }

    @Test("a escolha manual resiste ao sistema, e voltar a Automático aplica o idioma atual")
    func manualChoiceWins() {
        let system = SimulatedSystemLanguage(["pt-BR"], region: Self.brazil)
        let model = model(system)
        #expect(model.language.effective == .portuguese)
        model.setInterfaceLanguage(.portuguese)
        #expect(model.preferences.interfaceLanguage == .portuguese)
        system.change(to: ["en-GB", "pt-BR"])
        #expect(model.language.effective == .portuguese)
        model.setInterfaceLanguage(.system)
        #expect(model.language.effective == .english)
    }

    @Test("em Automático, acompanha a mudança do sistema e a volta ao primeiro plano", arguments: [
        NSLocale.currentLocaleDidChangeNotification, NSApplication.didBecomeActiveNotification,
    ])
    func followsSystem(notification: Notification.Name) {
        let system = SimulatedSystemLanguage(["pt-BR"], region: Self.brazil)
        let model = model(system)
        system.preferred = ["en-US"]
        #expect(model.language.effective == .portuguese)
        system.center.post(name: notification, object: nil)
        #expect(model.language.effective == .english)
        #expect(model.preferences.interfaceLanguage == .system, "o idioma calculado não substitui a escolha")
    }

    @Test("salva a escolha, mesmo igual ao idioma exibido, e não regrava a mesma")
    func savesOnlyChanges() async {
        let store = MemoryStore()
        let model = model(SimulatedSystemLanguage(["pt-BR"], region: Self.brazil), store: store)
        let before = model.saver.revision
        model.setInterfaceLanguage(.portuguese)
        #expect(model.saver.revision == before + 1)
        model.setInterfaceLanguage(.portuguese)
        #expect(model.saver.revision == before + 1)
        #expect(await model.saver.drain())

        let reopened = self.model(SimulatedSystemLanguage(["en-US"], region: Self.brazil), store: store)
        #expect(reopened.preferences.interfaceLanguage == .portuguese)
        #expect(reopened.language.effective == .portuguese)
    }
}

/// Armazenamento em memória que devolve o último estado gravado, como reabrir o app.
private final class MemoryStore: PersistencePort, Sendable {
    private let state = Mutex<PersistedState?>(nil)
    func load() -> PersistenceLoadResult { state.withLock { $0.map(PersistenceLoadResult.loaded) ?? .empty } }
    func save(_ new: PersistedState) throws { state.withLock { $0 = new } }
}
