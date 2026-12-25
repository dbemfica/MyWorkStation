import Foundation
import Testing
import Domain

/// O histórico do terminal tem limite de bytes, não só de linhas: uma saída sem quebras não cresce sem fim.
@Suite("Limite de bytes do terminal")
struct TerminalByteLimitTests {
    @Test("saída enorme sem quebra de linha fica no limite e mantém o fim")
    func hugeLineIsBounded() {
        var buffer = TerminalScrollback()
        let chunk = String(repeating: "x", count: 64 * 1024)
        for _ in 0..<80 {
            buffer.append(chunk)
            #expect(buffer.text.utf8.count <= TerminalScrollback.byteLimit)
        }
        buffer.append("fim")
        #expect(buffer.text.replacingOccurrences(of: "\n", with: "").hasSuffix("xfim"))
        #expect(buffer.droppedLines > 0)
        #expect(buffer.text.split(separator: "\n").allSatisfy { $0.utf8.count <= TerminalScrollback.lineByteLimit })
    }

    @Test("poucas linhas longas também respeitam o limite, e as mais antigas saem primeiro")
    func longLinesAreBounded() {
        var buffer = TerminalScrollback()
        for i in 0..<400 { buffer.append("\(i):" + String(repeating: "y", count: 10_000) + "\n") }
        #expect(buffer.text.utf8.count <= TerminalScrollback.byteLimit)
        #expect(buffer.text.hasPrefix("\(buffer.droppedLines):"))
        #expect(buffer.text.contains("\n399:"))
    }

    @Test("a divisão não parte caracteres nem sequências de escape")
    func splittingKeepsCharacters() {
        // O deslocamento põe cada caractere em todas as posições possíveis em volta do corte.
        for offset in 0..<30 {
            var buffer = TerminalScrollback()
            let filler = String(repeating: "a", count: TerminalScrollback.lineByteLimit - offset)
            let end = "é👨‍👩‍👧🇧🇷e\u{301}🙂fim"
            buffer.append(filler + "\u{1B}[3")
            buffer.append("1m" + end)
            let lines = buffer.text.split(separator: "\n", omittingEmptySubsequences: false)
            #expect(lines.joined() == filler + end, "deslocamento \(offset)")
            #expect(Array(lines.joined()) == Array(lines.flatMap { Array($0) }), "deslocamento \(offset)")
        }
    }

    @Test("apagar, retorno de carro e limpar mantêm a conta de bytes")
    func editsKeepTheCount() {
        var buffer = TerminalScrollback()
        for _ in 0..<300 {
            buffer.append(String(repeating: "é", count: 5_000) + "\r")
            buffer.append("barra\u{08}\u{08}\n")
        }
        // Se o que foi apagado ainda contasse, linhas curtas teriam saído pelo limite.
        #expect(buffer.droppedLines == 0)
        #expect(buffer.text == String(repeating: "bar\n", count: 300))
        buffer.clear()
        #expect(buffer.text.isEmpty)
    }

    @Test("a troca aplicada na tela reproduz o texto depois do descarte por bytes")
    func outputEditStillMatches() {
        var buffer = TerminalScrollback()
        var shown = "", dropped = 0
        for i in 0..<60 {
            buffer.append(String(repeating: "\(i % 10)", count: 50_000))
            let edit = OutputEdit(from: shown, to: buffer.text, droppedLines: buffer.droppedLines - dropped)
            let kept = shown.utf16.dropFirst(edit.removedPrefix).dropLast(edit.removedSuffix)
            shown = String(decoding: Array(kept), as: UTF16.self) + edit.inserted
            dropped = buffer.droppedLines
            #expect(shown == buffer.text)
        }
        #expect(dropped > 0)
    }
}
