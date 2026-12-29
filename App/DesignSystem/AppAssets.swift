import Foundation
import SwiftUI

/// Imagens do catálogo do app. O pacote principal só é o do app quando ele roda sozinho: nos testes é o do Xcode,
/// e as marcas sairiam em branco. A busca segue o pacote onde este código foi compilado.
enum AppAssets {
    private final class Anchor {}
    static let bundle = Bundle(for: Anchor.self)
}

extension Image {
    init(appAsset name: String) { self.init(name, bundle: AppAssets.bundle) }
}
