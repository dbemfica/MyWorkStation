import SwiftUI

extension View {
    /// Mão de clique sobre um controle. Aplique logo após o controle, antes de `disabled`, para que o cursor
    /// volte à seta quando ele estiver desabilitado. `WSButtonStyle` já inclui.
    func clickableCursor() -> some View { modifier(ClickableCursor()) }
}

struct ClickableCursor: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled

    static func showsHand(isEnabled: Bool) -> Bool { isEnabled }

    func body(content: Content) -> some View {
        content.pointerStyle(Self.showsHand(isEnabled: isEnabled) ? .link : nil)
    }
}
