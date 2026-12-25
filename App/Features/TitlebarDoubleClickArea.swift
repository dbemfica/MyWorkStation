import SwiftUI
import AppKit

/// Faixa invisível da barra de título: duplo clique alterna entre tela cheia e a janela restaurada.
/// Um clique simples continua arrastando a janela, como na barra nativa.
struct TitlebarDoubleClickArea: NSViewRepresentable {
    func makeNSView(context: Context) -> TitlebarDoubleClickView {
        let view = TitlebarDoubleClickView()
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.group)
        view.setAccessibilityLabel("Barra de título")
        view.setAccessibilityIdentifier("barra de título")
        return view
    }

    func updateNSView(_ nsView: TitlebarDoubleClickView, context: Context) {}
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
