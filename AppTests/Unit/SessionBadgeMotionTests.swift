import AppKit
import SwiftUI
import Testing
import Domain

/// O indicador de sessão em execução fica na tela por minutos. Conta layouts, não tempo: cada quadro de uma animação
/// do SwiftUI refaz o layout da janela na thread principal, e a do Core Animation não refaz nada.
@MainActor
@Suite("Movimento do status da sessão")
struct SessionBadgeMotionTests {
    private final class CountingHost: NSHostingView<AnyView> {
        var layouts = 0
        override func layout() {
            layouts += 1
            super.layout()
        }
    }

    /// Monta o status numa janela que nunca é mostrada.
    private func mount(_ kind: SessionBadge.Kind, in presentation: WindowPresentation? = nil) -> (OffscreenWindow, CountingHost) {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let window = OffscreenWindow(contentRect: NSRect(origin: OffscreenWindow.origin, size: CGSize(width: 200, height: 40)),
                                     styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = CountingHost(rootView: AnyView(SessionBadgeView(badge: SessionBadge(kind: kind, since: nil))
            .environment(\.windowPresentation, presentation)))
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        return (window, host)
    }

    private func close(_ window: NSWindow) {
        window.contentView = nil
        window.close()
    }

    private func pulse(in host: NSView) -> PulsingSymbolView? { HeadlessApp.view(PulsingSymbolView.self, in: host) }

    @Test("a sessão em execução não refaz o layout enquanto nada muda", arguments: [SessionBadge.Kind.working, .preparing, .goal])
    func idleBadgeDoesNotLayOut(kind: SessionBadge.Kind) async throws {
        let (window, host) = mount(kind)
        defer { close(window) }
        try await Task.sleep(for: .milliseconds(300))
        host.layouts = 0
        try await Task.sleep(for: .milliseconds(700))
        #expect(host.layouts <= 2, "layouts parados: \(host.layouts)")
    }

    @Test("o símbolo pulsa em foco e fica parado, ainda visível, fora dele")
    func pulsesOnlyInFocus() async throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let monitor = WindowActivityMonitor(fixed: .focused), presentation = WindowPresentation()
        let (window, host) = mount(.working, in: presentation)
        defer { close(window) }
        monitor.attach(window, presentation)
        monitor.evaluate()
        let symbol = try #require(pulse(in: host))
        #expect(symbol.isPulsing && symbol.image != nil)
        #expect(symbol.frame.width > 0 && symbol.frame.height > 0)
        monitor.simulate(.visible)
        try await TestModel.waitUntil("o pulso para") { !symbol.isPulsing }
        #expect(symbol.window === window && symbol.image != nil && symbol.alphaValue == 1)
        monitor.simulate(.focused)
        try await TestModel.waitUntil("o pulso volta") { symbol.isPulsing }
    }

    @Test("o pulso volta quando a linha sai da janela e entra de novo")
    func pulseSurvivesRemount() {
        let window = OffscreenWindow(contentRect: NSRect(origin: OffscreenWindow.origin, size: CGSize(width: 40, height: 40)),
                                     styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { close(window) }
        let symbol = PulsingSymbolView()
        symbol.pulses = true
        #expect(!symbol.isPulsing, "fora da janela nada anima")
        window.contentView?.addSubview(symbol)
        #expect(symbol.isPulsing)
        symbol.removeFromSuperview()
        #expect(!symbol.isPulsing)
        window.contentView?.addSubview(symbol)
        #expect(symbol.isPulsing)
    }

    @Test("status que não é de execução não pulsa")
    func otherKindsStayStill() {
        for kind in [SessionBadge.Kind.waiting, .approval, .failed, .done] {
            let (window, host) = mount(kind)
            #expect(pulse(in: host)?.isPulsing != true, "\(kind)")
            close(window)
        }
    }
}
