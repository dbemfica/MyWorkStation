import Foundation
import Testing
import Domain
import Application

@MainActor
@Suite("Apresentação dos comandos da conversa")
struct ActivityPresentationTests {
    private func command(_ id: String, state: ActivityItem.State, exitCode: Int? = nil) -> ActivityItem {
        ActivityItem(id: id, kind: .command, title: "swift test", exitCode: exitCode, state: state)
    }

    /// Um comando que falhou não deve destacar o cabeçalho do grupo: o erro fica dentro do item, recolhido.
    @Test func groupHeaderDoesNotHighlightFailedCommands() {
        let header = ActivityGroupPresentation.header(for: [command("a", state: .completed), command("b", state: .failed, exitCode: 1)])
        #expect(header.symbol == "checkmark.circle.fill")
        #expect(header.tone == .good)
        #expect(header.isRunning == false)
    }

    /// Enquanto um comando roda, o grupo mostra progresso, sem destacar a falha de outro comando.
    @Test func runningGroupShowsProgressWithoutHighlightingFailures() {
        let header = ActivityGroupPresentation.header(for: [command("a", state: .failed, exitCode: 1), command("b", state: .running)])
        #expect(header.isRunning)
        #expect(header.symbol == nil)
        #expect(header.tone == .busy)
    }

    /// Na linha recolhida, um comando que falhou não aparece em vermelho.
    @Test func failedRowIsNeutralWhileCollapsed() {
        let row = ActivityRowPresentation(item: command("b", state: .failed, exitCode: 1))
        #expect(row.statusTone == .neutral)
    }

    /// O código de saída continua disponível para quem expande o item.
    @Test func exitCodeIsAvailableInTheExpandedDetail() {
        let row = ActivityRowPresentation(item: command("b", state: .failed, exitCode: 1))
        #expect(row.exitLabel == "Código de saída: 1")
    }

    @Test func successfulCommandKeepsItsSuccessTone() {
        let row = ActivityRowPresentation(item: command("c", state: .completed, exitCode: 0))
        #expect(row.statusTone == .good)
    }
}
