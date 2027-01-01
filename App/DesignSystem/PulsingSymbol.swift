import AppKit
import SwiftUI

/// Símbolo seminegrito que pulsa enquanto algo está em andamento. Ocupa o mesmo espaço do `Image` equivalente.
///
/// `symbolEffect` refaz o layout da janela a cada quadro, na thread principal. Aqui a opacidade é animada pelo
/// Core Animation: o servidor de desenho faz os quadros e o app fica parado.
struct PulsingSymbol: View {
    let name: String
    let size: CGFloat
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.windowPresentation) private var window

    var body: some View {
        // O símbolo escondido dá o tamanho e a linha de base; o desenho é da view por cima.
        Image(systemName: name)
            .font(.system(size: size, weight: .semibold))
            .hidden()
            .overlay { Symbol(name: name, size: size, color: color, pulses: !reduceMotion && window?.animates != false) }
    }

    private struct Symbol: NSViewRepresentable {
        let name: String
        let size: CGFloat
        let color: Color
        let pulses: Bool

        func makeNSView(context: Context) -> PulsingSymbolView { PulsingSymbolView() }

        func updateNSView(_ view: PulsingSymbolView, context: Context) {
            view.show(name, configuration: NSImage.SymbolConfiguration(pointSize: size, weight: .semibold), color: NSColor(color))
            view.pulses = pulses
        }

        func sizeThatFits(_ proposal: ProposedViewSize, nsView: PulsingSymbolView, context: Context) -> CGSize? {
            proposal.replacingUnspecifiedDimensions(by: nsView.intrinsicContentSize)
        }
    }
}

/// Desenha o símbolo e anima só a camada dele. Decorativa: quem usa descreve o estado em texto.
final class PulsingSymbolView: NSImageView {
    private static let key = "pulse"
    private var name: String?

    var pulses = false {
        didSet { if pulses != oldValue { refresh() } }
    }

    var isPulsing: Bool { layer?.animation(forKey: Self.key) != nil }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        imageScaling = .scaleNone
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) não é usado") }

    func show(_ name: String, configuration: NSImage.SymbolConfiguration, color: NSColor) {
        if name != self.name || configuration != symbolConfiguration {
            self.name = name
            symbolConfiguration = configuration
            image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        }
        if contentTintColor != color { contentTintColor = color }
    }

    /// Sair da janela descarta as animações da camada.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refresh()
    }

    /// O clique é da linha que contém o símbolo.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func refresh() {
        guard pulses, window != nil else {
            layer?.removeAnimation(forKey: Self.key)
            return
        }
        guard !isPulsing else { return }
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 1
        pulse.toValue = 0.35
        pulse.duration = 0.9
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        // Minimizar ou ocultar a janela não pode encerrar o pulso.
        pulse.isRemovedOnCompletion = false
        layer?.add(pulse, forKey: Self.key)
    }
}
