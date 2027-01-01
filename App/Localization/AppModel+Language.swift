import SwiftUI
import Application
import Domain

extension AppModel {
    /// Troca o idioma na hora e agenda a gravação. A mesma escolha não regrava nada.
    func setInterfaceLanguage(_ choice: InterfaceLanguage) {
        guard preferences.interfaceLanguage != choice else { return }
        updatePreferences { $0.interfaceLanguage = choice }
        language.choose(choice)
    }

    /// Texto pronto para AppKit, barra de menus e notificações, que não leem o ambiente do SwiftUI.
    func text(_ text: UIText) -> String { text.resolved(in: language.locale) }
    func text(_ text: AppText) -> String { self.text(UIText(text)) }
}

/// Aplica o idioma da interface ao conteúdo.
private struct InterfaceLanguageScope: ViewModifier {
    @Environment(AppModel.self) private var model
    func body(content: Content) -> some View { content.environment(\.locale, model.language.locale) }
}

extension View {
    func interfaceLanguage() -> some View { modifier(InterfaceLanguageScope()) }

    // O SwiftUI devolve `\.locale` ao idioma do sistema dentro de folhas e popovers. Estas versões reaplicam o da
    // interface; `scripts/check-translations.py` recusa as originais.

    func interfaceSheet(isPresented: Binding<Bool>, onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping () -> some View) -> some View {
        sheet(isPresented: isPresented, onDismiss: onDismiss) { content().interfaceLanguage() }
    }

    func interfaceSheet<Item: Identifiable>(item: Binding<Item?>, onDismiss: (() -> Void)? = nil,
                                            @ViewBuilder content: @escaping (Item) -> some View) -> some View {
        sheet(item: item, onDismiss: onDismiss) { content($0).interfaceLanguage() }
    }

    func interfacePopover(isPresented: Binding<Bool>, arrowEdge: Edge? = nil, @ViewBuilder content: @escaping () -> some View) -> some View {
        popover(isPresented: isPresented, arrowEdge: arrowEdge) { content().interfaceLanguage() }
    }
}
