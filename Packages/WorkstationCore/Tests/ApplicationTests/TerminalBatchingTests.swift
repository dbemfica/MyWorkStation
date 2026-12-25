import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

/// A saída do terminal entra em lotes, com o mesmo texto do processamento trecho a trecho.
@MainActor
@Suite("Saída do terminal em lotes")
struct TerminalBatchingTests {
    private func started() async -> (TerminalsController, FakeTerminalPort, SessionID) {
        let port = FakeTerminalPort()
        let terminals = TerminalsController(port: port, shell: "/bin/sh", outputInterval: .milliseconds(20))
        let id = SessionID()
        await terminals.start(id, directory: "/sintetico")
        return (terminals, port, id)
    }

    private func settle(_ condition: () -> Bool) async {
        for _ in 0..<500 where !condition() { try? await Task.sleep(for: .milliseconds(3)) }
        #expect(condition())
    }

    @Test("rajada vira poucos avisos e mantém escapes divididos, retorno de carro, apagar e o limite de linhas")
    func burstKeepsTheText() async {
        let (terminals, port, id) = await started()
        var chunks = ["\u{1B}", "[3", "1mver", "melho\u{1B}[0m\r", "\nbarra 10%\r", "barra 20%", "ab\u{8}", "c\n", "\u{1B}]0;tít", "ulo\u{7}ok\n"]
        chunks += (0..<6000).map { "linha \($0)\n" }
        chunks.append("fim")
        var reference = TerminalScrollback()
        for chunk in chunks { reference.append(chunk); port.last?.emit(chunk) }
        await settle { terminals.text(id).hasSuffix("fim") }
        #expect(terminals.text(id) == reference.text)
        #expect(terminals.revision(id) < 100)
    }

    @Test("a última saída aparece antes do aviso de término")
    func lastOutputSurvivesTheExit() async {
        let (terminals, port, id) = await started()
        for i in 0..<5 { port.last?.emit("\(i) ") }
        port.last?.finish()
        await settle { !terminals.isRunning(id) }
        #expect(terminals.text(id) == "0 1 2 3 4 \n[processo encerrado]\n")
    }

    @Test("limpar e reiniciar descartam o lote que esperava")
    func clearAndRestartDropThePendingBatch() async {
        let (terminals, port, id) = await started()
        port.last?.emit("primeiro ")
        await settle { terminals.text(id) == "primeiro " }
        port.last?.emit("antigo ")
        for _ in 0..<20 { await Task.yield() }
        terminals.clear(id)
        try? await Task.sleep(for: .milliseconds(60))
        #expect(terminals.text(id).contains("primeiro") == false)
        terminals.clear(id)

        port.last?.emit("a ")
        await settle { terminals.text(id).hasSuffix("a ") }
        port.last?.emit("b ")
        for _ in 0..<20 { await Task.yield() }
        await terminals.restart(id, directory: "/sintetico")
        port.last?.emit("novo")
        await settle { terminals.text(id).hasSuffix("novo") }
        #expect(port.started.count == 2)
    }

    @Test("saída de uma sessão não avisa a tela de outra")
    func sessionsAreIndependent() async {
        let (terminals, port, id) = await started()
        let other = SessionID()
        let first = port.last
        await terminals.start(other, directory: "/sintetico")
        final class Flag: @unchecked Sendable { var fired = false }
        let flag = Flag()
        withObservationTracking { _ = terminals.text(other); _ = terminals.isRunning(other) } onChange: { flag.fired = true }
        first?.emit("oi")
        await settle { terminals.text(id) == "oi" }
        #expect(flag.fired == false)
    }

    @Test("largura repetida não grava de novo")
    func sameWidthIsNotSaved() {
        let panels = SidePanelController()
        let id = SessionID()
        panels.open(.terminal, in: id)
        var changes = 0
        panels.onChange = { changes += 1 }
        panels.setWidth(100_000, in: id)
        panels.setWidth(200_000, in: id)
        #expect(changes == 1)
        #expect(panels.state(for: id).width == SidePanelState.clamped(100_000))
    }
}
