import AppKit
import Testing

/// Barra de título com uma janela falsa: registra os pedidos em vez de mexer na tela.
@MainActor
@Suite("Barra de título")
struct TitlebarTests {
    final class RecordingWindow: NSWindow {
        var requests: [String] = []
        override func toggleFullScreen(_ sender: Any?) { requests.append("tela cheia") }
        override func performDrag(with event: NSEvent) { requests.append("arrastar") }
    }

    private func click(_ count: Int, in window: RecordingWindow) throws {
        let view = TitlebarDoubleClickView()
        window.contentView = view
        let event = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                    windowNumber: 0, context: nil, eventNumber: 0, clickCount: count, pressure: 1))
        view.mouseDown(with: event)
    }

    @Test("duplo clique alterna a tela cheia; clique simples arrasta a janela")
    func doubleClickTogglesFullScreen() throws {
        let window = RecordingWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        try click(2, in: window)
        #expect(window.requests == ["tela cheia"])
        try click(1, in: window)
        #expect(window.requests == ["tela cheia", "arrastar"])
    }
}
