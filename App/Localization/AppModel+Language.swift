import SwiftUI
import Application

extension AppModel {
    /// Troca o idioma na hora e agenda a gravação. A mesma escolha não regrava nada.
    func setInterfaceLanguage(_ choice: InterfaceLanguage) {
        guard preferences.interfaceLanguage != choice else { return }
        updatePreferences { $0.interfaceLanguage = choice }
        language.choose(choice)
    }

    /// Texto pronto para AppKit, barra de menus e notificações, que não leem o ambiente do SwiftUI.
    func text(_ text: UIText) -> String { text.resolved(in: language.locale) }
}

/// Aplica o idioma da interface a uma janela. Folhas e menus dela herdam o ambiente.
private struct InterfaceLanguageScope: ViewModifier {
    @Environment(AppModel.self) private var model
    func body(content: Content) -> some View { content.environment(\.locale, model.language.locale) }
}

extension View {
    func interfaceLanguage() -> some View { modifier(InterfaceLanguageScope()) }
}
