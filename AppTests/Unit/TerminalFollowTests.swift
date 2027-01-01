import AppKit
import Domain
import Testing

/// O TextKit 2 estima a altura do que não está à vista e a corrige ao rolar: ir ao fim uma vez pode parar antes dele.
@MainActor
@Suite("Terminal acompanha o fim")
struct TerminalFollowTests {
    private func terminal() -> OutputScrollView {
        let view = OutputScrollView(frame: NSRect(x: 0, y: 0, width: 480, height: 600))
        view.output.textContainerInset = NSSize(width: 12, height: 12)
        view.followsEnd = true
        view.apply(OutputTextStyle(size: 12))
        return view
    }

    private func distanceToEnd(_ view: OutputScrollView) -> CGFloat {
        abs(view.output.frame.maxY - view.contentView.bounds.maxY)
    }

    @Test("saída contínua com descarte de linhas termina cada trecho no fim")
    func staysAtTheEndWhileDroppingLines() {
        let view = terminal()
        var buffer = TerminalScrollback(maxLines: 500)
        var line = 0
        for _ in 0..<90 {
            var chunk = ""
            while chunk.utf8.count < 5000 {
                chunk += "linha \(line) " + String(repeating: "x", count: line * 37 % 300) + "\n"
                line += 1
            }
            buffer.append(chunk)
            view.show(buffer.text, droppedLines: buffer.droppedLines)
            #expect(distanceToEnd(view) <= 1)
            view.layoutSubtreeIfNeeded()
            #expect(distanceToEnd(view) <= 1)
        }
        #expect(buffer.droppedLines > 1000)
        #expect(view.output.string == buffer.text)
    }

    @Test("texto que chega depois de um layout vazio vai ao fim sem esperar outro layout")
    func followsTextThatArrivesAfterAnEmptyLayout() {
        let view = terminal()
        view.show("")
        view.layoutSubtreeIfNeeded()
        view.show((0..<300).map { "linha sintética \($0)\n" }.joined())
        #expect(view.contentView.bounds.minY > 1000)
        #expect(distanceToEnd(view) <= 1)
    }
}
