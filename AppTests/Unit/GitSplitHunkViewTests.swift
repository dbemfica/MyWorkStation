import AppKit
import Testing
import Domain

/// Alinhamento dos dois lados do bloco editável, fora de qualquer janela.
@MainActor
@Suite("Git: bloco editável do diff")
struct GitSplitHunkViewTests {
    private func view(_ body: String, width: CGFloat = 700) throws -> GitSplitHunkView {
        let hunk = try #require(GitDiff("@@ -1,9 +1,9 @@\n" + body).hunks.first)
        let view = GitSplitHunkView()
        view.show(.init(patch: body, hunk: 0, revision: 0), source: hunk, text: hunk.newText, language: "swift")
        view.setFrameSize(NSSize(width: width, height: view.height(forWidth: width)))
        view.layoutSubtreeIfNeeded()
        return view
    }

    /// Topo de cada linha do texto, na posição do bloco.
    private func tops(_ text: GitDiffTextView) throws -> [CGFloat] {
        let manager = try #require(text.layoutManager), container = try #require(text.textContainer)
        manager.ensureLayout(for: container)
        return text.paragraphs.map { range in
            let length = (text.string as NSString).length
            let rect = range.location >= length ? manager.extraLineFragmentRect
                : manager.lineFragmentRect(forGlyphAt: manager.glyphIndexForCharacter(at: range.location), effectiveRange: nil)
            return rect.minY + text.frame.minY
        }
    }

    private func expectAligned(_ view: GitSplitHunkView, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let old = view.pairs.indices.filter { view.pairs[$0].old != nil }.map { view.tops[$0] }
        let new = view.pairs.indices.filter { view.pairs[$0].new != nil }.map { view.tops[$0] }
        #expect(try tops(view.old) == old, sourceLocation: sourceLocation)
        #expect(try tops(view.new) == new, sourceLocation: sourceLocation)
    }

    private nonisolated static let long = String(repeating: "palavra ", count: 30)

    @Test("linhas que quebram, sobras e remoções no começo ficam na mesma altura dos dois lados", arguments: [
        " um\n+novo\n+outro\n dois\n", "-a\n-b\n um\n+c\n", "-\(long)\n+curta\n dois\n", "-curta\n+\(long)\n+\(long)\n dois\n-fim\n",
        " \tum\n-é 🙂\n+ação\n dois\n+\n",
    ])
    func alignment(body: String) throws {
        for width in [700.0, 420] { try expectAligned(try view(body, width: width)) }
    }

    @Test("apagar as linhas adicionadas avisa o texto novo, realinha e pode ser desfeito")
    func deleting() throws {
        let view = try view(" um\n-velho\n+novo\n+outro\n+mais\n dois\n")
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 300), styleMask: [], backing: .buffered, defer: true)
        window.contentView = view
        var texts: [String] = []
        view.onChange = { texts.append($0) }
        let range = (view.new.string as NSString).range(of: "novo\noutro\nmais\n")
        view.new.insertText("", replacementRange: range)
        #expect(texts == ["um\ndois"])
        #expect(view.pairs.count == 3)
        #expect(view.height(forWidth: 700) == 60)
        try expectAligned(view)
        view.undoManager(for: view.new)?.undo()
        #expect(view.new.string == "um\nnovo\noutro\nmais\ndois")
        try expectAligned(view)
        view.new.insertText("", replacementRange: NSRange(location: 0, length: (view.new.string as NSString).length))
        #expect(view.new.frame.minY == 0)
        #expect(view.pairs.allSatisfy { $0.new == nil })
    }

    @Test("o desenho não sai da área do bloco")
    func clipping() throws { #expect(try view(" um\n+novo\n").clipsToBounds) }

    @Test("o lado esquerdo não aceita edição e o conteúdo novo zera o desfazer")
    func reload() throws {
        let view = try view(" um\n+novo\n")
        #expect(!view.old.isEditable && view.new.isEditable)
        view.new.insertText("x", replacementRange: NSRange(location: 0, length: 0))
        let hunk = try #require(GitDiff("@@ -1 +1 @@\n-a\n+b\n").hunks.first)
        view.show(.init(patch: "b", hunk: 0, revision: 0), source: hunk, text: hunk.newText, language: "swift")
        #expect(view.old.string == "a" && view.new.string == "b")
        #expect(view.undoManager(for: view.new)?.canUndo == false)
        try expectAligned(view)
    }
}
