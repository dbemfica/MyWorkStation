import Foundation
import Testing
@testable import Domain

@Suite("Painel direito")
struct SidePanelTests {
    @Test("abrir uma aba a seleciona e não duplica")
    func openSelectsWithoutDuplicating() {
        var panel = SidePanelState()
        panel.open(.diff)
        panel.open(.terminal)
        panel.open(.diff)
        #expect(panel.tabs == [.diff, .terminal])
        #expect(panel.selected == .diff)
        #expect(panel.isCollapsed == false)
    }

    @Test("fechar a aba selecionada seleciona a vizinha")
    func closeSelectsNeighbor() {
        var panel = SidePanelState()
        panel.open(.diff)
        panel.open(.files)
        panel.open(.terminal)
        panel.select(.files)
        panel.close(.files)
        #expect(panel.tabs == [.diff, .terminal])
        #expect(panel.selected == .terminal)
        panel.close(.terminal)
        #expect(panel.selected == .diff)
        panel.close(.diff)
        #expect(panel.selected == nil)
        #expect(panel.isVisible == false)
    }

    @Test("recolher esconde sem perder abas; abrir uma aba mostra de novo")
    func collapseKeepsTabs() {
        var panel = SidePanelState()
        panel.open(.browser)
        panel.toggleCollapsed()
        #expect(panel.isVisible == false)
        #expect(panel.tabs == [.browser])
        panel.open(.browser)
        #expect(panel.isVisible)
    }

    @Test("largura fica entre o mínimo e o máximo")
    func widthClamped() {
        var panel = SidePanelState()
        panel.setWidth(10)
        #expect(panel.width == SidePanelState.minWidth)
        panel.setWidth(5000)
        #expect(panel.width == SidePanelState.maxWidth)
    }

    @Test("aba de outra sessão tem identidade própria e sobrevive à codificação")
    func sessionTabCodable() throws {
        let other = SessionID()
        var panel = SidePanelState()
        panel.open(.session(other))
        panel.open(.device)
        let data = try JSONEncoder().encode(panel)
        let decoded = try JSONDecoder().decode(SidePanelState.self, from: data)
        #expect(decoded == panel)
        #expect(SidePanelTab.session(other).id != SidePanelTab.session(SessionID()).id)
    }

    @Test("removeSession fecha as abas que apontam para a sessão apagada")
    func removeSessionTabs() {
        let other = SessionID()
        var panel = SidePanelState()
        panel.open(.diff)
        panel.open(.session(other))
        panel.removeTabs(for: other)
        #expect(panel.tabs == [.diff])
        #expect(panel.selected == .diff)
    }

    @Test("o menu + oferece só as ferramentas que ainda não estão abertas")
    func addableTabs() {
        var panel = SidePanelState()
        panel.open(.diff)
        panel.open(.terminal)
        #expect(!panel.addableTools.contains(.diff))
        #expect(panel.addableTools.contains(.browser))
        #expect(panel.addableTools.count == SidePanelTab.tools.count - 2)
    }
}

@Suite("Scrollback do terminal")
struct TerminalScrollbackTests {
    @Test("remove sequências de escape ANSI e trata retorno de carro")
    func stripsEscapes() {
        var buffer = TerminalScrollback()
        buffer.append("\u{1B}[1;32mok\u{1B}[0m\r\nlinha\u{1B}]0;titulo\u{07}\n")
        #expect(buffer.text == "ok\nlinha\n")
    }

    @Test("backspace apaga o caractere anterior")
    func backspace() {
        var buffer = TerminalScrollback()
        buffer.append("abc\u{08}\u{08}x")
        #expect(buffer.text == "ax")
    }

    @Test("guarda só as últimas linhas acima do limite")
    func boundedLines() {
        var buffer = TerminalScrollback(maxLines: 3)
        buffer.append("1\n2\n3\n4\n5")
        #expect(buffer.text == "3\n4\n5")
        #expect(buffer.droppedLines == 2)
    }

    @Test("sequência de escape partida entre dois pedaços não vaza")
    func splitEscape() {
        var buffer = TerminalScrollback()
        buffer.append("a\u{1B}[3")
        buffer.append("1mb")
        #expect(buffer.text == "ab")
    }
}
