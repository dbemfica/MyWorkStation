import Foundation

/// Barra de rolagem fina, que só aparece ao rolar, mesmo com mouse conectado.
///
/// Trocar `scrollerStyle` numa `NSScrollView` já montada muda a largura da conversa e faz o SwiftUI pular medidas da
/// rolagem: quem lia mais acima era levado ao fim. Definida antes das telas, a preferência vale desde o primeiro layout.
enum ScrollerPreference {
    /// A mesma chave de "Mostrar barras de rolagem" nos Ajustes do Sistema.
    static let key = "AppleShowScrollBars"

    /// Vale para todo o app e só neste processo: nada é gravado nas preferências.
    @MainActor
    static func useOverlay() {
        let defaults = UserDefaults.standard
        var arguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        arguments[key] = "WhenScrolling"
        defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
    }
}
