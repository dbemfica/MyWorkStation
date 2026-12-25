import SwiftUI

/// Deslize ao acompanhar a resposta. A rolagem vai ao fim na hora, e só o desenho sai da posição anterior até a nova.
/// Animar a própria rolagem disputava a posição com o leitor: quem subia durante o deslize era puxado de volta ao fim.
@MainActor
@Observable
final class DrawnGlide {
    /// Soma do que a rolagem já andou deslizando. O desenho persegue este valor.
    private(set) var travelled: CGFloat = 0
    @ObservationIgnored private var armed = false
    @ObservationIgnored private var lastOffset: CGFloat?

    /// O próximo avanço da rolagem vem de conteúdo novo e desliza.
    func arm() { armed = true }

    /// Posição atual da rolagem; `nil` quando o leitor não está no fim.
    func moved(to offset: CGFloat?, viewport: CGFloat) {
        defer { lastOffset = offset }
        guard let offset else { armed = false; return }
        guard armed, let lastOffset, offset > lastOffset + 0.5 else { return }
        armed = false
        // Avanço maior começa mais perto: longe demais, o alto da tela ficaria sem linhas montadas.
        travelled += min(offset - lastOffset, viewport / 2)
    }
}

/// Lê o deslize no próprio corpo: a conversa não é refeita quando ele muda.
struct DrawnGlideModifier: ViewModifier {
    let glide: DrawnGlide

    func body(content: Content) -> some View {
        let travelled = glide.travelled
        content.animation(.easeOut(duration: Tokens.Motion.transition)) {
            // Fora do layout: as medidas da rolagem e do marcador do fim não veem o deslize.
            $0.modifier(DrawnOffset(target: travelled, current: travelled).ignoredByLayout())
        }
    }
}

/// `target` muda na hora e `current` anima até ele. A diferença é quanto falta deslizar.
struct DrawnOffset: GeometryEffect {
    let target: CGFloat
    var current: CGFloat

    var animatableData: CGFloat {
        get { current }
        set { current = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 0, y: target - current))
    }
}
