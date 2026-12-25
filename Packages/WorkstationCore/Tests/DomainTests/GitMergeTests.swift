import Foundation
import Testing
import Domain

@Suite("Git: mesclagem em três partes")
struct GitMergeTests {
    private let base = "a\nb\nc\nd\ne\nf\ng\n"

    private func kinds(_ merge: GitMerge) -> [GitMerge.Kind] { merge.chunks.map(\.kind) }
    private func id(_ merge: GitMerge, _ kind: GitMerge.Kind) throws -> Int { try #require(merge.chunks.first { $0.kind == kind }?.id) }

    @Test("separa mudança de um lado, mudança do outro e conflito")
    func chunks() {
        let merge = GitMerge(base: base, current: "a\nB\nc\nd\ne\nF1\ng\n", incoming: "a\nb\nc\nD\ne\nF2\ng\n")
        #expect(kinds(merge) == [.common, .change(.current), .common, .change(.incoming), .common, .conflict, .common])
        #expect(merge.conflictCount == 1)
        #expect(merge.pendingChanges == 2)
        #expect(!merge.isComplete)
        #expect(merge.text == base)
    }

    @Test("a mesma mudança nos dois lados já entra no resultado")
    func sameChange() {
        let merge = GitMerge(base: "a\nb\nc\n", current: "a\nX\nc\n", incoming: "a\nX\nc\n")
        #expect(merge.text == "a\nX\nc\n")
        #expect(merge.isComplete)
    }

    @Test("aplicar os dois lados combina os trechos na ordem escolhida")
    func combine() throws {
        var merge = GitMerge(base: "a\nb\nc\n", current: "a\n1\nc\n", incoming: "a\n2\nc\n")
        let id = try id(merge, .conflict)
        merge.apply(.incoming, to: id)
        #expect(merge.text == "a\n2\nc\n")
        #expect(merge.resolvedConflicts == 0)
        merge.apply(.current, to: id)
        merge.apply(.current, to: id)
        #expect(merge.text == "a\n2\n1\nc\n")
        #expect(merge.resolvedConflicts == 1)
        #expect(merge.isComplete)
    }

    @Test("ignorar os dois lados mantém a base")
    func ignore() throws {
        var merge = GitMerge(base: "a\nb\nc\n", current: "a\n1\nc\n", incoming: "a\n2\nc\n")
        let id = try id(merge, .conflict)
        merge.ignore(.current, in: id)
        #expect(!merge.isComplete)
        merge.ignore(.incoming, in: id)
        #expect(merge.isComplete)
        #expect(merge.text == "a\nb\nc\n")
    }

    @Test("só fica pronto com as mudanças sem conflito decididas também")
    func changesNeedADecision() throws {
        var merge = GitMerge(base: base, current: "a\nB\nc\nd\ne\nF1\ng\n", incoming: "a\nb\nc\nD\ne\nF2\ng\n")
        merge.apply(.current, to: try id(merge, .conflict))
        merge.ignore(.incoming, in: try id(merge, .conflict))
        #expect(merge.resolvedConflicts == 1)
        #expect(!merge.isComplete)
        merge.applyChanges(from: .current)
        #expect(merge.pendingChanges == 1)
        merge.applyChanges()
        #expect(merge.isComplete)
        #expect(merge.text == "a\nB\nc\nD\ne\nF1\ng\n")
    }

    @Test("aceitar um lado inteiro devolve exatamente aquele arquivo", arguments: GitMergeSide.allCases)
    func accept(side: GitMergeSide) {
        let current = "a\r\nB\r\nc\r\nd\r\n", incoming = "a\r\nc\r\nD\r\nx"
        var merge = GitMerge(base: "a\r\nb\r\nc\r\nd\r\n", current: current, incoming: incoming)
        merge.accept(side)
        #expect(merge.isComplete)
        #expect(merge.text == (side == .current ? current : incoming))
    }

    @Test("editar não decide sozinho, e aplicar um lado depois não apaga o que foi escrito")
    func edit() throws {
        var merge = GitMerge(base: "a\r\nb\r\nc\r\n", current: "a\r\n1\r\nc\r\n", incoming: "a\r\n2\r\nc\r\n")
        let id = try id(merge, .conflict)
        merge.edit(id, text: "x\ny")
        #expect(merge.text == "a\r\nx\r\ny\r\nc\r\n")
        #expect(!merge.isComplete)
        merge.apply(.current, to: id)
        #expect(merge.text == "a\r\nx\r\ny\r\n1\r\nc\r\n")
        merge.confirm(id)
        #expect(merge.isComplete)
        merge.edit(id, text: "")
        #expect(merge.text == "a\r\nc\r\n")
    }

    @Test("a última linha sem quebra não gruda na linha seguinte ao combinar")
    func missingNewline() throws {
        var merge = GitMerge(base: "a\nb", current: "a\n1", incoming: "a\n2")
        let id = try id(merge, .conflict)
        merge.apply(.current, to: id)
        #expect(merge.text == "a\n1")
        merge.apply(.incoming, to: id)
        #expect(merge.text == "a\n1\n2")
    }

    @Test("sem base, o que difere é conflito e o que é igual fica fora dele")
    func withoutBase() {
        let merge = GitMerge(base: nil, current: "x\n1\ny\n", incoming: "x\n2\ny\nz\n")
        #expect(kinds(merge) == [.common, .conflict, .common, .conflict])
    }

    @Test("arquivos vazios e muito diferentes não travam")
    func extremes() {
        #expect(GitMerge(base: "", current: "", incoming: "").isComplete)
        #expect(kinds(GitMerge(base: "", current: "a\n", incoming: "")) == [.change(.current)])
        let a = (0..<20_000).map { "a\($0)\n" }.joined(), b = (0..<20_000).map { "b\($0)\n" }.joined()
        #expect(GitMerge(base: a, current: b, incoming: a).chunks.count == 1)
        let edited = a.replacingOccurrences(of: "a10000\n", with: "novo\n")
        #expect(kinds(GitMerge(base: a, current: edited, incoming: a)) == [.common, .change(.current), .common])
    }

    @Test("a numeração do resultado acompanha o tamanho de cada trecho")
    func numbering() throws {
        var merge = GitMerge(base: "a\nb\nc\n", current: "a\n1\n2\nc\n", incoming: "a\n3\nc\n")
        #expect(merge.resultStarts == [1, 2, 3])
        merge.apply(.current, to: try id(merge, .conflict))
        #expect(merge.resultStarts == [1, 2, 4])
    }

    @Test("os nomes dos lados vêm dos marcadores do Git")
    func labels() {
        let working = "a\n<<<<<<< HEAD\n1\n=======\n2\n>>>>>>> abc123 (Ajusta tela)\nb\n"
        #expect(GitConflict.labels(in: working)?.current == "HEAD")
        #expect(GitConflict.labels(in: working)?.incoming == "abc123 (Ajusta tela)")
        #expect(GitConflict.labels(in: "nada") == nil)
        #expect(GitConflict.hasMarkers(working))
        #expect(!GitConflict.hasMarkers("a\n=======\nb"))
    }
}
