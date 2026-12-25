import Testing
import Domain
@testable import Application

/// Cada projeto pode seguir um processo próprio, com estados diferentes para o mesmo tipo de item.
@Suite("Quadro com vários projetos")
struct WorkBoardProjectsTests {
    static let loja = WorkItem(number: 1, title: "A", scope: "Loja", kind: "Task", state: "To Do", isOpen: true)
    static let portal = WorkItem(number: 2, title: "B", scope: "Portal", kind: "Task", state: "Active", isOpen: true)
    let board = WorkBoard(items: [loja, portal], states: [
        WorkItemType(scope: "Loja", kind: "Task"): ["To Do", "Doing", "Done"],
        WorkItemType(scope: "Portal", kind: "Task"): ["New", "Active", "Closed"],
    ])

    @Test("um item só pode ir para os estados do próprio projeto")
    func statesBelongToTheProject() {
        #expect(board.states(for: Self.loja) == ["To Do", "Doing", "Done"])
        #expect(board.states(for: Self.portal) == ["New", "Active", "Closed"])
    }

    @Test("com vários projetos, só aparecem colunas com itens")
    func severalProjectsHideEmptyColumns() {
        #expect(board.columns == ["To Do", "Active"])
        #expect(board.scopes == ["Loja", "Portal"])
    }

    @Test("escolher um projeto mostra o processo dele")
    func oneProjectShowsItsProcess() {
        let one = board.only("Portal")
        #expect(one.items == [Self.portal])
        #expect(one.columns == ["New", "Active"])
        #expect(board.only(nil) == board)
    }
}

@Suite("Remoto do Azure DevOps")
struct AzureRemoteNameTests {
    @Test("nomes com espaço chegam codificados na URL e viram o nome do projeto")
    func encodedNamesAreDecoded() {
        #expect(RemoteRepository.parse("https://dev.azure.com/exemplo/Portal%20Web/_git/app%20novo")?.scope == "Portal Web/app novo")
        #expect(RemoteRepository.parse("git@ssh.dev.azure.com:v3/exemplo/Portal%20Web/app")?.scope == "Portal Web/app")
    }
}
