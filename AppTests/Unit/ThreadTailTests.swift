import CoreGraphics
import Testing

/// Trecho final da conversa, montado por inteiro; o resto fica na pilha preguiçosa.
@MainActor
@Suite struct ThreadTailTests {
    private func ids(_ range: Range<Int>) -> [String] { range.map { "b\($0)" } }

    @Test func aShortConversationIsMountedWhole() {
        #expect(ThreadTail().start(of: ids(0..<10), following: true) { _ in ["Texto curto"] } == 0)
        #expect(ThreadTail().start(of: [], following: true) { _ in [] } == 0)
    }

    @Test func shortRowsFillMoreThanAnyWindow() {
        let start = ThreadTail().start(of: ids(0..<500), following: true) { _ in [] }
        #expect(CGFloat(500 - start) * ThreadTail.minimumRowHeight >= ThreadTail.minimumHeight)
        #expect(500 - start < ThreadTail.rowLimit)
    }

    @Test func aLongAnswerIsEnoughByItselfWithWhatComesBelow() {
        let start = ThreadTail().start(of: ids(0..<30), following: true) { $0 == "b27" ? [String(repeating: "x", count: 100_000)] : ["Texto curto"] }
        #expect(start == 27)
    }

    @Test func shortParagraphsCountAsLines() {
        let text = String(repeating: "Exemplo.\n\n", count: 50)
        #expect(ThreadTail().start(of: ids(0..<30), following: true) { _ in [text, text] } == 29)
    }

    @Test func rowsStayWhereTheyAreUntilTheTailGetsTooLong() {
        let tail = ThreadTail()
        let start = tail.start(of: ids(0..<100), following: true) { _ in [] }
        #expect(tail.start(of: ids(0..<101), following: true) { _ in [] } == start)
        let end = start + ThreadTail.rowLimit
        #expect(tail.start(of: ids(0..<end), following: true) { _ in [] } == start)
        #expect(tail.start(of: ids(0..<end + 1), following: true) { _ in [] } > start)
    }

    @Test func aReaderFurtherUpNeverSeesARowMove() {
        let tail = ThreadTail()
        let start = tail.start(of: ids(0..<100), following: true) { _ in [] }
        #expect(tail.start(of: ids(0..<400), following: false) { _ in [] } == start)
        #expect(tail.start(of: ids(0..<400), following: true) { _ in [] } > start)
    }

    @Test func startsOverWhenTheFirstRowIsGone() {
        let tail = ThreadTail()
        _ = tail.start(of: ids(0..<100), following: true) { _ in [] }
        #expect(tail.start(of: ids(0..<5), following: false) { _ in [] } == 0)
    }

    @Test func theTextIsMeasuredOnlyWhenTheStartIsChosen() {
        let tail = ThreadTail()
        var reads = 0
        _ = tail.start(of: ids(0..<100), following: true) { _ in reads += 1; return [] }
        let chosen = reads
        _ = tail.start(of: ids(0..<101), following: true) { _ in reads += 1; return [] }
        #expect(reads == chosen)
    }
}
