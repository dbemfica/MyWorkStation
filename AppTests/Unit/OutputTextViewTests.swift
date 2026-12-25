import AppKit
import Domain
import Testing

/// Conta o que é escrito e medido na saída aberta, e confere que leitura e seleção não são perdidas.
@MainActor
@Suite("Saída de comando e terminal")
struct OutputTextViewTests {
    private let line = "linha de saída sintética do comando 1234567890\n"

    private func view(follows: Bool = false, lineHeight: CGFloat? = 21) -> OutputScrollView {
        let view = OutputScrollView(frame: NSRect(x: 0, y: 0, width: 600, height: 220))
        view.followsEnd = follows
        view.apply(OutputTextStyle(size: 13, lineHeight: lineHeight))
        view.layoutSubtreeIfNeeded()
        return view
    }

    private func distanceToEnd(_ view: OutputScrollView) -> CGFloat {
        view.output.frame.maxY - view.contentView.bounds.maxY
    }

    @Test("trecho novo escreve só ele mesmo, e texto igual não escreve nada")
    func appendsOnlyTheNewText() {
        let view = view()
        var text = String(repeating: line, count: 1300)
        view.show(text)
        let start = view.writtenCharacters
        for i in 0..<50 {
            text += "item \(i % 10)\n"
            view.show(text)
            view.show(text)
        }
        #expect(view.writtenCharacters - start == 50 * 7)
        #expect(view.output.string == text)
    }

    @Test("terminal no limite de linhas tira o começo sem reescrever o resto")
    func trimsTheStart() {
        let view = view(follows: true, lineHeight: nil)
        var buffer = TerminalScrollback(maxLines: 500)
        for _ in 0..<600 { buffer.append(line) }
        view.show(buffer.text, droppedLines: buffer.droppedLines)
        let start = view.writtenCharacters
        for i in 0..<40 {
            buffer.append("item \(i % 10)\n")
            view.show(buffer.text, droppedLines: buffer.droppedLines)
            #expect(distanceToEnd(view) < 1)
        }
        #expect(view.writtenCharacters - start == 40 * 7)
        #expect(view.output.string == buffer.text)

        buffer.clear()
        buffer.append("depois de limpar")
        view.show(buffer.text, droppedLines: buffer.droppedLines)
        #expect(view.output.string == "depois de limpar")
    }

    @Test("sem acompanhar o fim, a leitura e a seleção ficam onde estavam")
    func keepsReadingPositionAndSelection() {
        let view = view()
        var text = String(repeating: line, count: 200)
        view.show(text)
        view.layoutSubtreeIfNeeded()
        #expect(view.contentView.bounds.minY == 0)
        view.contentView.scroll(to: NSPoint(x: 0, y: 100))
        view.output.setSelectedRange(NSRange(location: 60, length: 20))
        for i in 0..<10 {
            text += "item \(i)\n"
            view.show(text)
            view.layoutSubtreeIfNeeded()
        }
        #expect(view.contentView.bounds.minY == 100)
        #expect(view.output.selectedRange() == NSRange(location: 60, length: 20))
    }

    @Test("trecho selecionado continua o mesmo quando o começo é descartado, e encolhe se saiu junto")
    func selectionFollowsTheText() {
        let view = view()
        view.show("um\ndois\ntrês\n")
        view.output.setSelectedRange(NSRange(location: 3, length: 4))
        view.show("dois\ntrês\nquatro\n", droppedLines: 1)
        #expect(view.output.selectedRange() == NSRange(location: 0, length: 4))
        view.show("três\nquatro\ncinco\n", droppedLines: 2)
        #expect(view.output.selectedRange() == NSRange(location: 0, length: 0))
        #expect(view.output.string == "três\nquatro\ncinco\n")
    }

    @Test("terminal reaberto já aparece no fim, com a margem de baixo")
    func opensAtTheEnd() {
        let view = OutputScrollView(frame: .zero)
        view.followsEnd = true
        view.output.textContainerInset = NSSize(width: 12, height: 12)
        view.apply(OutputTextStyle(size: 12))
        view.show(String(repeating: line, count: 300))
        view.setFrameSize(NSSize(width: 500, height: 300))
        view.layoutSubtreeIfNeeded()
        #expect(view.contentView.bounds.minY > 1000)
        #expect(distanceToEnd(view) < 1)
    }

    @Test("altura acompanha o texto curto, para no limite e não é medida de novo por texto que chega ao fim")
    func heightFollowsShortText() {
        let view = view()
        view.show("uma")
        #expect(view.height(width: 600, limit: 220) == 21)
        view.show("uma\nduas\n")
        // A linha vazia depois da última quebra também conta, como na versão anterior.
        #expect(view.height(width: 600, limit: 220) == 63)
        view.show(String(repeating: "palavra ", count: 60))
        #expect(view.height(width: 200, limit: 220) == 220)
        #expect(view.height(width: 2000, limit: 220) < 220)

        var text = String(repeating: line, count: 1000)
        view.show(text)
        #expect(view.height(width: 600, limit: 220) == 220)
        let measured = view.heightMeasurements
        for i in 0..<20 {
            text += "item \(i)\n"
            view.show(text)
            #expect(view.height(width: 600, limit: 220) == 220)
        }
        #expect(view.heightMeasurements == measured)
    }

    @Test("linhas desenhadas têm a altura do estilo, também com emoji, e somam a altura medida")
    func drawnLinesMatchTheMeasuredHeight() throws {
        let view = view()
        for text in ["a\nb\nc", "a\n日本 👍\nc", "a\nb\n", String(repeating: "palavra ", count: 200)] {
            view.show(text)
            let layout = try #require(view.output.textLayoutManager)
            layout.ensureLayout(for: layout.documentRange)
            var tops: [CGFloat] = []
            layout.enumerateTextLayoutFragments(from: nil, options: [.ensuresLayout, .ensuresExtraLineFragment]) { fragment in
                tops += fragment.textLineFragments.map { fragment.layoutFragmentFrame.minY + $0.typographicBounds.minY }
                return true
            }
            for (top, next) in zip(tops, tops.dropFirst()) { #expect(abs(next - top - 21) < 0.01, "\(text.prefix(10)): \(tops.prefix(4))") }
            #expect(view.height(width: 600, limit: 10_000) == CGFloat(tops.count) * 21)
            // O layout não conta a folga abaixo da última linha: o texto cabe na altura medida, sem linha sobrando.
            let slack = view.height(width: 600, limit: 10_000) - layout.usageBoundsForTextContainer.height
            #expect(slack >= 0 && slack < 21)
        }
    }

    @Test("texto novo sai com a mesma letra, e trocar a letra não reescreve o texto")
    func styleReachesAllText() throws {
        let view = view()
        view.show("a\n")
        view.show("a\nb")
        let storage = try #require(view.output.textStorage)
        func sizes() -> [CGFloat] {
            (0..<storage.length).compactMap { (storage.attribute(.font, at: $0, effectiveRange: nil) as? NSFont)?.pointSize }
        }
        #expect(sizes() == [13, 13, 13])
        let written = view.writtenCharacters
        view.apply(OutputTextStyle(size: 16, lineHeight: 26))
        #expect(sizes() == [16, 16, 16])
        #expect(view.writtenCharacters == written)
        #expect(view.height(width: 600, limit: 220) == 52)
    }

    @Test("a rolagem passa para a conversa quando a saída cabe ou já está na borda")
    func wheelReachesTheConversation() {
        let view = view()
        view.show("curta")
        view.layoutSubtreeIfNeeded()
        #expect(view.passesOn(deltaY: 5))
        #expect(view.passesOn(deltaY: -5))
        view.show(String(repeating: line, count: 100))
        view.layoutSubtreeIfNeeded()
        // Positivo leva ao início; negativo, ao fim.
        #expect(view.passesOn(deltaY: 5))
        #expect(!view.passesOn(deltaY: -5))
        view.contentView.scroll(to: NSPoint(x: 0, y: 100))
        #expect(!view.passesOn(deltaY: 5))
        #expect(!view.passesOn(deltaY: -5))
        view.output.scrollToEndOfDocument(nil)
        view.layoutSubtreeIfNeeded()
        #expect(!view.passesOn(deltaY: 5))
        #expect(view.passesOn(deltaY: -5))
    }

    @Test("a saída é só leitura")
    func isReadOnly() {
        let view = view()
        #expect(!view.output.isEditable)
        #expect(view.output.isSelectable)
    }
}
