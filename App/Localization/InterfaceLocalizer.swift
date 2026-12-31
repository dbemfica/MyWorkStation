import AppKit
import Observation
import Application

/// Idiomas e região que o macOS informa ao app. Os testes usam uma versão simulada.
@MainActor
class SystemLanguage {
    var preferred: [String] { Locale.preferredLanguages }
    var region: Locale { .current }
    var center: NotificationCenter { .default }
}

/// Valores fixos, para testes e execução simulada: o resultado não depende do Mac.
final class SimulatedSystemLanguage: SystemLanguage {
    private var languages: [String]
    private let fixedRegion: Locale
    private let ownCenter = NotificationCenter()

    init(_ preferred: [String] = ["pt-BR"], region: Locale = Locale(identifier: "pt_BR")) {
        languages = preferred
        fixedRegion = region
    }

    override var preferred: [String] {
        get { languages }
        set { languages = newValue }
    }
    override var region: Locale { fixedRegion }
    override var center: NotificationCenter { ownCenter }

    /// Muda a lista e avisa, como o macOS faz.
    func change(to preferred: [String]) {
        languages = preferred
        ownCenter.post(name: NSLocale.currentLocaleDidChangeNotification, object: nil)
    }
}

/// Idioma em uso na interface, separado da escolha salva e da região do Mac. Só publica quando muda.
@MainActor
@Observable
final class InterfaceLocalizer {
    private(set) var effective: EffectiveLanguage
    /// Palavras no idioma da interface; região, calendário e horas do sistema.
    private(set) var locale: Locale
    @ObservationIgnored private var choice: InterfaceLanguage
    @ObservationIgnored private let system: SystemLanguage
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []

    init(choice: InterfaceLanguage, system: SystemLanguage) {
        self.choice = choice
        self.system = system
        let language = EffectiveLanguage.resolve(choice: choice, preferred: system.preferred)
        effective = language
        locale = Self.locale(language, region: system.region)
        // Sem sondagem: o macOS avisa a mudança, e a volta ao primeiro plano cobre o que não gerou aviso.
        observers = [NSLocale.currentLocaleDidChangeNotification, NSApplication.didBecomeActiveNotification].map { name in
            system.center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                // O aviso sai na thread de quem o postou.
                if Thread.isMainThread {
                    MainActor.assumeIsolated { self?.refresh() }
                } else {
                    Task { @MainActor in self?.refresh() }
                }
            }
        }
    }

    isolated deinit { observers.forEach(system.center.removeObserver) }

    func choose(_ choice: InterfaceLanguage) {
        self.choice = choice
        refresh()
    }

    func refresh() {
        let language = EffectiveLanguage.resolve(choice: choice, preferred: system.preferred)
        let locale = Self.locale(language, region: system.region)
        if effective != language { effective = language }
        if self.locale != locale { self.locale = locale }
    }

    func locale(for language: EffectiveLanguage) -> Locale { Self.locale(language, region: system.region) }

    private static func locale(_ language: EffectiveLanguage, region: Locale) -> Locale {
        let code: Locale.LanguageCode = language == .portuguese ? "pt" : "en"
        // No mesmo idioma, o do sistema serve inteiro, com os formatos que a pessoa personalizou.
        if region.language.languageCode == code { return region }
        var components = Locale.Components(locale: region)
        components.languageComponents = Locale.Language.Components(languageCode: code, region: language == .portuguese ? "BR" : "US")
        components.region = region.region
        components.calendar = region.calendar.identifier
        components.hourCycle = region.hourCycle
        components.firstDayOfWeek = region.firstDayOfWeek
        components.measurementSystem = region.measurementSystem
        components.numberingSystem = region.numberingSystem
        components.timeZone = nil
        return Locale(components: components)
    }
}
