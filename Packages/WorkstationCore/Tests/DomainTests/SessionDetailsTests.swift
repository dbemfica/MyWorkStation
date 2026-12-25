import Foundation
import Testing
@testable import Domain

@Suite("Detalhes da sessão")
struct SessionDetailsTests {
    private func edit(_ input: String?, _ state: ActivityItem.State = .completed) -> ActivityItem {
        ActivityItem(id: UUID().uuidString, kind: .fileChange, title: "a", input: input, state: state)
    }

    @Test("conta mensagens e comandos e soma o uso")
    func counts() {
        let provider = ConnectorID("fake")
        var s = AgentSession(title: "T", project: "P", selection: AgentSelection(providerID: provider, modelID: "m"))
        s.messages = [Message(role: .user, text: "AB#1"), Message(role: .agent, text: "AB#2"), Message(role: .agent, text: "fim"), Message(role: .system, text: "x")]
        s.activities = [ActivityItem(id: "1", kind: .command, title: "ls"), edit("/r/a")]
        s.usageRecords = [3, 4].map { UsageRecord(runID: RunID("r"), providerID: provider, modelID: "m", date: Date(), usage: TokenUsage(inputTokens: $0)) }
        let details = SessionDetails(s)
        #expect(details.userMessages == 1 && details.agentMessages == 2)
        #expect(details.commands == 1)
        #expect(details.usage.inputTokens == 7)
        #expect(details.userReferences.map(\.label) == ["AB#1"])
        #expect(details.agentReferences.map(\.label) == ["AB#2"])
    }

    @Test("arquivos editados vêm do mais recente, completos e sem os recusados")
    func editedPaths() {
        var s = AgentSession(title: "T", project: "P", workingDirectory: "/r", selection: AgentSelection(providerID: ConnectorID("f"), modelID: "m"))
        s.activities = [edit("/r/a"), edit("b\n/r/c"), edit("/r/d", .declined), edit("/r/e", .failed), edit(nil)]
        #expect(SessionDetails.editedPaths(in: s) == ["/r/b", "/r/c", "/r/a"])
    }

    @Test("a pasta do Git é a da edição mais recente", arguments: [
        (["/r/.worktrees/x/a", "/r/b"], "/r/.worktrees/x"),
        (["/r/b", "/r/.worktrees/x/a"], "/r"),
        // Worktree já removida: o caminho cai no repositório que a continha.
        (["/r/.worktrees/antiga/a"], "/r"),
        // Fora de todos, e prefixo de nome parecido, não contam.
        (["/tmp/z", "/r2/a"], "/apps/w"),
        ([], "/apps/w"),
    ])
    func gitFolder(_ edited: [String], _ expected: String) {
        let folder = SessionGitFolder.choose(from: ["/r", "/r/.worktrees/x", "/apps/w"], edited: edited, base: "/apps/w/pasta")
        #expect(folder == expected)
    }

    @Test("sem pasta conhecida, usa o primeiro repositório; sem repositório, nada")
    func fallback() {
        #expect(SessionGitFolder.choose(from: ["/a", "/b"], edited: [], base: "/") == "/a")
        #expect(SessionGitFolder.choose(from: [], edited: ["/a"], base: "/a") == nil)
    }
}
