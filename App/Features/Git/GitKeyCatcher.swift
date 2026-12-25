import SwiftUI
import AppKit

/// Recebe as letras soltas do diff. É uma view AppKit porque o foco do SwiftUI no contêiner
/// acende o anel de todos os botões dentro dele.
struct GitKeyCatcher: NSViewRepresentable {
    /// Cada valor novo traz o teclado para cá.
    let request: Int
    /// Ao aparecer sozinha, não tira o teclado de quem está digitando.
    var yieldsToText = false
    /// Devolve se a letra foi usada.
    let onLetter: (String) -> Bool

    func makeNSView(context: Context) -> CatcherView { CatcherView() }

    func updateNSView(_ view: CatcherView, context: Context) {
        view.onLetter = onLetter
        view.yieldsToText = yieldsToText
        view.focus(for: request)
    }

    final class CatcherView: NSView {
        var onLetter: (String) -> Bool = { _ in false }
        var yieldsToText = false
        private var pending: Int?
        private var answered: Int?

        override var acceptsFirstResponder: Bool { true }
        override var canBecomeKeyView: Bool { false }

        func focus(for request: Int) {
            guard request != answered else { return }
            pending = request
            takeFocus()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            takeFocus()
        }

        private func takeFocus() {
            guard let request = pending, let window else { return }
            pending = nil
            answered = request
            if yieldsToText, window.firstResponder is NSText { return }
            window.makeFirstResponder(self)
        }

        override func keyDown(with event: NSEvent) {
            let modifiers = event.modifierFlags.intersection([.command, .control, .option])
            if modifiers.isEmpty, let letter = event.charactersIgnoringModifiers?.lowercased(), onLetter(letter) { return }
            super.keyDown(with: event)
        }
    }
}
