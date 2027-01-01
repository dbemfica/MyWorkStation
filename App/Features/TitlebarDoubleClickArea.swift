import SwiftUI
import AppKit

/// Faixa invisível da barra de título: duplo clique alterna entre tela cheia e a janela restaurada.
/// Um clique simples continua arrastando a janela, como na barra nativa.
struct TitlebarDoubleClickArea: NSViewRepresentable {
    func makeNSView(context: Context) -> TitlebarDoubleClickView {
        let view = TitlebarDoubleClickView()
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.group)
        view.setAccessibilityIdentifier("barra de título") // sem-traducao: identificador
        return view
    }

    func updateNSView(_ nsView: TitlebarDoubleClickView, context: Context) {
        nsView.setAccessibilityLabel(UIText(.appTitleBar).resolved(in: context.environment.locale))
    }
}

final class TitlebarDoubleClickView: NSView {
    override func mouseDown(with event: NSEvent) {
        guard let window else { return super.mouseDown(with: event) }
        if event.clickCount == 2 {
            window.toggleFullScreen(nil)
        } else {
            window.performDrag(with: event)
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
