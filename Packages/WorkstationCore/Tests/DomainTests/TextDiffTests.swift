import Testing
import Domain

@Suite("Diferença de texto por linha")
struct TextDiffTests {
    @Test func marksOnlyWhatChanged() {
        let lines = TextDiff.lines(from: "a\nb\nc", to: "a\nx\nc\nd")
        #expect(lines.map(\.kind) == [.same, .removed, .added, .same, .added])
        #expect(lines.map(\.text) == ["a", "b", "x", "c", "d"])
    }

    @Test func emptyTextHasNoLines() {
        #expect(TextDiff.lines(from: "", to: "a").map(\.kind) == [.added])
        #expect(TextDiff.lines(from: "", to: "").isEmpty)
    }

    /// Longe da mudança, as linhas iguais viram um aviso de quantas são.
    @Test func hidesDistantLines() {
        let old = (0..<20).map(String.init).joined(separator: "\n")
        let lines = TextDiff.lines(from: old, to: old + "\nfim", context: 2)
        #expect(lines.map(\.text) == ["18 linhas iguais", "18", "19", "fim"])
        #expect(lines.first?.kind == .hidden)
    }
}
