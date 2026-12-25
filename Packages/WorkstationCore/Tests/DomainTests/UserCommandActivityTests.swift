import Foundation
import Testing
@testable import Domain

@Suite("Comando do usuário na sessão")
struct UserCommandActivityTests {
    private func session() -> AgentSession {
        var s = AgentSession(title: "S", project: "P", selection: AgentSelection(providerID: ConnectorID("fake"), modelID: "m"))
        var mine = ActivityItem(id: "meu", kind: .command, title: "ls")
        mine.startedByUser = true
        s.startActivity(mine)
        s.startActivity(ActivityItem(id: "agente", kind: .command, title: "pwd"))
        return s
    }

    @Test("o fim do turno do agente não encerra o comando do usuário")
    func turnEndKeepsTheCommand() {
        var s = session()
        s.closeRunningActivities(runID: nil, state: .declined)
        #expect(s.activities.map(\.state) == [.running, .declined])
        s.closeUserCommands()
        #expect(s.activities.map(\.state) == [.declined, .declined])
    }

    @Test("a marca sobrevive à gravação e estados antigos continuam legíveis")
    func codable() throws {
        let data = try JSONEncoder().encode(session().activities)
        #expect(try JSONDecoder().decode([ActivityItem].self, from: data).map(\.isUserCommand) == [true, false])
        #expect(!String(decoding: try JSONEncoder().encode(ActivityItem(id: "a", kind: .command, title: "x")), as: UTF8.self).contains("startedByUser"))
    }

    @Test("a saída do comando guarda o fim, a partir de uma linha inteira")
    func keepsTheEnd() {
        var item = ActivityItem(id: "a", kind: .command, title: "x")
        item.replaceOutput(keepingEndOf: (0..<20_000).map { "linha \($0)" }.joined(separator: "\n"))
        #expect(item.output.hasSuffix("linha 19999"))
        #expect(item.output.hasPrefix("linha "))
        #expect(item.output.utf8.count <= ActivityItem.outputLimit)
        #expect(item.outputTruncated)
        item.replaceOutput(keepingEndOf: "curta")
        #expect(item.output == "curta" && !item.outputTruncated)
    }
}
