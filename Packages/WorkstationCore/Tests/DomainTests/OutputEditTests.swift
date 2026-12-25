import Testing
@testable import Domain

/// A troca precisa sempre chegar ao texto novo e escrever só o que mudou.
@Suite("Troca mínima da saída")
struct OutputEditTests {
    private func apply(_ edit: OutputEdit, to old: String) -> String {
        let units = Array(old.utf16)
        let kept = units[edit.removedPrefix..<(units.count - edit.removedSuffix)]
        return String(decoding: kept + Array(edit.inserted.utf16), as: UTF16.self)
    }

    @Test("texto que cresce só acrescenta o trecho novo")
    func growth() {
        let old = String(repeating: "linha sintética\n", count: 2000)
        let edit = OutputEdit(from: old, to: old + "fim")
        #expect(edit.removedPrefix == 0)
        #expect(edit.removedSuffix == 0)
        #expect(edit.inserted == "fim")
        #expect(OutputEdit(from: old, to: old).isEmpty)
    }

    @Test("última linha reescrita troca só o final dela")
    func rewrittenLine() {
        let edit = OutputEdit(from: "início\nbarra 10%", to: "início\nbarra 20%\n")
        #expect(edit.removedSuffix == 3)
        #expect(edit.inserted == "20%\n")
    }

    @Test("linhas descartadas saem do início, contadas em UTF-16")
    func droppedLines() {
        let edit = OutputEdit(from: "é 👍🏽\nb\nc", to: "b\nc\nd", droppedLines: 1)
        #expect(edit.removedPrefix == "é 👍🏽\n".utf16.count)
        #expect(edit.removedSuffix == 0)
        #expect(edit.inserted == "\nd")
    }

    @Test("caractere que muda no meio dos bytes é trocado inteiro")
    func scalarBoundary() {
        // "é" e "è" começam com o mesmo byte em UTF-8; os dois emojis também.
        for (old, new) in [("caf\u{E9}", "caf\u{E8}"), ("a👍", "a👎"), ("ab", "ab\u{301}")] {
            let edit = OutputEdit(from: old, to: new)
            #expect(Array(apply(edit, to: old).unicodeScalars) == Array(new.unicodeScalars))
            #expect(edit.inserted.unicodeScalars.count == 1)
        }
    }

    @Test("qualquer dica de linhas chega ao texto certo", arguments: [0, 1, 2, 3, 50])
    func wrongHintIsStillCorrect(dropped: Int) {
        let texts = ["", "a", "a\nb\nc", "b\nc\nd", "x\ny", "é\n👍\nz", "\n\n\n"]
        for old in texts {
            for new in texts {
                #expect(apply(OutputEdit(from: old, to: new, droppedLines: dropped), to: old) == new, "\(old) → \(new)")
            }
        }
    }

    @Test("terminal no limite de linhas escreve só o que chegou")
    func scrollbackAtTheLimit() {
        var buffer = TerminalScrollback(maxLines: 100)
        for i in 0..<200 { buffer.append("linha \(i)\n") }
        for i in 200..<260 {
            let (old, dropped) = (buffer.text, buffer.droppedLines)
            let chunk = i.isMultiple(of: 5) ? "barra 1%\rlinha \(i)\nmais\n" : "linha \(i)\n"
            buffer.append(chunk)
            let edit = OutputEdit(from: old, to: buffer.text, droppedLines: buffer.droppedLines - dropped)
            #expect(apply(edit, to: old) == buffer.text)
            #expect(edit.inserted.count <= chunk.count)
            #expect(edit.removedSuffix == 0)
        }
    }
}
