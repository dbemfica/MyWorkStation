import Testing
import Domain
@testable import Application

/// Lista do Azure Boards: tipos do filtro, busca por título ou ID e fase de cada estado.
@Suite("Lista de itens de trabalho")
struct WorkItemListTests {
    static let story = WorkItem(number: 1842, title: "Salvar preferências", scope: "Loja", kind: "User Story", state: "Doing", isOpen: true, assignee: "Ana")
    static let bug = WorkItem(number: 1837, title: "Corrigir busca", scope: "Loja", kind: "Bug", state: "New", isOpen: true, labels: ["urgente"])
    static let otherBug = WorkItem(number: 12, title: "Revisar 1842", scope: "Portal", kind: "Bug", state: "Doing", isOpen: true)
    let board = WorkBoard(items: [story, bug, otherBug], states: [:], phases: [
        WorkItemType(scope: "Loja", kind: "User Story"): ["Doing": .inProgress],
        WorkItemType(scope: "Portal", kind: "Bug"): ["Doing": .resolved],
    ])

    @Test("o filtro oferece cada tipo uma vez, na ordem da lista")
    func kinds() { #expect(board.kinds == ["User Story", "Bug"]) }

    @Test("a busca olha só título e ID, sem diferenciar maiúsculas nem acentos")
    func search() {
        #expect(board.items(kind: nil, titleOrNumber: "PREFERENCIAS") == [Self.story])
        #expect(board.items(kind: nil, titleOrNumber: " #18 ") == [Self.story, Self.bug])
        #expect(board.items(kind: nil, titleOrNumber: "1842") == [Self.story, Self.otherBug])
        #expect(board.items(kind: nil, titleOrNumber: "urgente").isEmpty)
        #expect(board.items(kind: nil, titleOrNumber: "Ana").isEmpty)
        #expect(board.items(kind: nil, titleOrNumber: "  ") == board.items)
    }

    @Test("tipo e busca valem juntos")
    func kindAndSearch() {
        #expect(board.items(kind: "Bug", titleOrNumber: "") == [Self.bug, Self.otherBug])
        #expect(board.items(kind: "Bug", titleOrNumber: "1842") == [Self.otherBug])
    }

    @Test("a fase segue o processo do projeto e do tipo; sem ela, só o item encerrado tem fase")
    func phases() {
        #expect(board.phase(of: Self.story) == .inProgress)
        #expect(board.phase(of: Self.otherBug) == .resolved)
        #expect(board.phase(of: Self.bug) == nil)
        var closed = Self.bug
        closed.isOpen = false
        #expect(board.phase(of: closed) == .completed)
        #expect(board.only("Loja").phase(of: Self.story) == .inProgress)
    }
}
