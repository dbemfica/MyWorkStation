import Testing
import Domain
@testable import Application

@Suite("Quadro de itens de trabalho")
struct WorkBoardTests {
    let mine = WorkItem(number: 1, title: "Exemplo simulado", scope: "simulado/projeto", state: "open", isOpen: true, assignee: "Simulado", labels: ["urgente"])
    let other = WorkItem(number: 3, title: "Item de outra pessoa", scope: "simulado/projeto", kind: "Bug", state: "Active", isOpen: true, assignee: "Colega simulado")

    @Test("a busca olha número, título, responsável e etiquetas, sem diferenciar maiúsculas")
    func searchLooksAtEveryVisibleField() {
        let board = WorkBoard(items: [mine, other], statesByKind: [:])
        #expect(board.items(matching: "OUTRA") == [other])
        #expect(board.items(matching: "#1") == [mine])
        #expect(board.items(matching: "colega") == [other])
        #expect(board.items(matching: "urgente") == [mine])
        #expect(board.items(matching: "   ") == [mine, other])
        #expect(board.items(matching: "inexistente").isEmpty)
    }

    @Test("colunas seguem a ordem dos estados de cada tipo, sem repetir")
    func columnsFollowTheStatesOfEachKind() {
        let board = WorkBoard(items: [mine, other], statesByKind: ["Issue": ["open", "closed"], "Bug": ["New", "Active", "Closed"]])
        #expect(board.columns == ["New", "Active", "open"])
    }

    @Test("coluna de estado concluído só aparece quando tem item")
    func finishedColumnsNeedItems() {
        var closed = mine
        closed.state = "closed"
        closed.isOpen = false
        #expect(WorkBoard(items: [mine], statesByKind: ["Issue": ["open", "closed"]]).columns == ["open"])
        #expect(WorkBoard(items: [closed], statesByKind: ["Issue": ["open", "closed"]]).columns == ["open", "closed"])
    }

    @Test("estado que o provedor não listou ainda ganha coluna")
    func unlistedStatesStillGetAColumn() {
        #expect(WorkBoard(items: [other], statesByKind: [:]).columns == ["Active"])
    }

    @Test("estados simulados têm rótulo em português; os do provedor ficam como vieram")
    func stateLabels() {
        #expect(WorkBoard.stateLabel("open") == "Aberta")
        #expect(WorkBoard.stateLabel("closed") == "Fechada")
        #expect(WorkBoard.stateLabel("Active") == "Active")
    }
}
