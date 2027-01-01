import Foundation
import Testing
@testable import Domain

@Suite("Atividade, uso e linha do tempo")
struct ActivityTests {
    func session() -> AgentSession {
        AgentSession(title: "A", project: "P", selection: AgentSelection(providerID: ConnectorID("codex"), modelID: "m"))
    }

    @Test func outputIsTruncatedAtLimitAndMarked() {
        var item = ActivityItem(id: "c1", kind: .command, title: "yes")
        item.appendOutput(String(repeating: "a", count: ActivityItem.outputLimit - 2))
        item.appendOutput("bcdef")
        #expect(item.output.utf8.count == ActivityItem.outputLimit)
        #expect(item.outputTruncated)
        item.appendOutput("ignorado")
        #expect(item.output.hasSuffix("abc"))
    }

    @Test func truncationNeverSplitsACharacter() {
        var item = ActivityItem(id: "c1", kind: .command, title: "x")
        item.appendOutput(String(repeating: "a", count: ActivityItem.outputLimit - 1))
        item.appendOutput("é")
        #expect(item.output.utf8.count == ActivityItem.outputLimit - 1)
        #expect(item.outputTruncated)
    }

    @Test func completingSetsStateAndEndTime() {
        var item = ActivityItem(id: "c1", kind: .command, title: "ls", startedAt: Date(timeIntervalSince1970: 10))
        item.apply(ActivityUpdate(id: "c1", outputDelta: "a\n"))
        item.apply(ActivityUpdate(id: "c1", output: "a\nb\n", exitCode: 0, state: .completed), at: Date(timeIntervalSince1970: 12.5))
        #expect(item.output == "a\nb\n")
        #expect(item.exitCode == 0)
        #expect(item.state == .completed)
        #expect(item.duration == 2.5)
    }

    @Test func timelineInterleavesActivityAfterTheMessageThatPrecededIt() {
        var s = session()
        let user = Message(role: .user, text: "Rode os testes")
        s.messages.append(user)
        s.startActivity(ActivityItem(id: "c1", kind: .command, title: "swift test"))
        let agent = Message(role: .agent, text: "Passaram.")
        s.messages.append(agent)
        s.startActivity(ActivityItem(id: "c2", kind: .fileChange, title: "README.md"))
        #expect(s.timeline.map(\.id) == ["m-\(user.id.uuidString)", "a-c1", "m-\(agent.id.uuidString)", "a-c2"])
    }

    @Test func restartingAnActivityKeepsItsPlaceAndOutput() {
        var s = session()
        s.messages.append(Message(role: .user, text: "x"))
        s.startActivity(ActivityItem(id: "c1", kind: .command, title: "ls", output: "parcial"))
        s.messages.append(Message(role: .agent, text: "y"))
        s.startActivity(ActivityItem(id: "c1", kind: .command, title: "ls -la"))
        #expect(s.activities.count == 1)
        #expect(s.activities[0].title == "ls -la")
        #expect(s.activities[0].output == "parcial")
        #expect(s.activities[0].afterMessageID == s.messages[0].id)
    }

    @Test func closingRunningActivitiesOnlyTouchesThatRun() {
        var s = session()
        s.startActivity(ActivityItem(id: "a", runID: RunID("r1"), kind: .command, title: "a"))
        s.startActivity(ActivityItem(id: "b", runID: RunID("r2"), kind: .command, title: "b"))
        s.closeRunningActivities(runID: RunID("r1"), state: .failed)
        #expect(s.activities.first { $0.id == "a" }?.state == .failed)
        #expect(s.activities.first { $0.id == "b" }?.state == .running)
    }

    @Test func activityCountIsBounded() {
        var s = session()
        for i in 0..<(AgentSession.activityLimit + 5) { s.startActivity(ActivityItem(id: "\(i)", kind: .toolCall, title: "t")) }
        #expect(s.activities.count == AgentSession.activityLimit)
        #expect(s.activities.first?.id == "5")
    }

    @Test func usageRecordsReplacePerRunAndTrackContext() {
        var s = session()
        let provider = ConnectorID("codex")
        s.recordUsage(UsageRecord(runID: RunID("r1"), providerID: provider, modelID: "m", date: Date(),
                                  usage: TokenUsage(inputTokens: 10, outputTokens: 5, contextTokens: 100, contextWindow: 1000)))
        s.recordUsage(UsageRecord(runID: RunID("r1"), providerID: provider, modelID: "m", date: Date(),
                                  usage: TokenUsage(inputTokens: 20, outputTokens: 8, contextTokens: 150, contextWindow: 1000)))
        s.recordUsage(UsageRecord(runID: RunID("r2"), providerID: provider, modelID: "m", date: Date(),
                                  usage: TokenUsage(inputTokens: 1, cachedInputTokens: 3, outputTokens: 1, costUSD: 0.5)))
        #expect(s.usageRecords.count == 2)
        #expect(s.totalUsage.inputTokens == 21)
        #expect(s.totalUsage.outputTokens == 9)
        #expect(s.totalUsage.costUSD == 0.5)
        #expect(s.contextUsage?.contextFraction == 0.15)
    }

    @Test func cacheRateAndSubtraction() {
        let total = TokenUsage(inputTokens: 25, cachedInputTokens: 75, outputTokens: 10)
        #expect(total.cacheHitRate == 0.75)
        let turn = total.subtracting(TokenUsage(inputTokens: 5, cachedInputTokens: 25, outputTokens: 4))
        #expect(turn.inputTokens == 20)
        #expect(turn.cachedInputTokens == 50)
        #expect(turn.outputTokens == 6)
        #expect(TokenUsage().cacheHitRate == nil)
    }

    @Test func runtimeInfoMergeKeepsKnownFields() {
        let a = RuntimeSessionInfo(model: "gpt", workingDirectory: "/p", cliVersion: "1.0")
        let b = a.merged(with: RuntimeSessionInfo(model: "gpt-2", permissionDescription: "default"))
        #expect(b == RuntimeSessionInfo(model: "gpt-2", workingDirectory: "/p", permissionDescription: "default", cliVersion: "1.0"))
    }

    @Test func permissionModeFallsBackToSupervised() {
        #expect(PermissionMode.acceptEdits.resolved(supported: [.auto]) == (.supervised, true))
        #expect(PermissionMode.auto.resolved(supported: [.auto]) == (.auto, false))
        #expect(PermissionMode.supervised.resolved(supported: []) == (.supervised, false))
    }

    @Test func schemaOneSessionDecodesWithEmptyActivity() throws {
        var old = session()
        old.messages.append(Message(role: .user, text: "oi"))
        // Sessão no formato do esquema 1: sem os campos de atividade, uso, plano e runtime.
        var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as! [String: Any]
        for key in ["activities", "plan", "usageRecords", "contextUsage", "runtimeInfo"] { object[key] = nil }
        let s = try JSONDecoder().decode(AgentSession.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(s.messages.count == 1)
        #expect(s.activities.isEmpty)
        #expect(s.usageRecords.isEmpty)
        #expect(s.timeline.count == 1)
    }

    @Test func sessionWithActivityRoundTrips() throws {
        var s = session()
        s.messages.append(Message(role: .user, text: "x"))
        s.startActivity(ActivityItem(id: "c1", kind: .command, title: "ls", output: "a"))
        s.plan = AgentPlan(steps: [.init(text: "Ler", status: .completed), .init(text: "Corrigir", status: .inProgress)])
        s.runtimeInfo = RuntimeSessionInfo(model: "m", cliVersion: "2")
        let data = try JSONEncoder().encode(s)
        let back = try JSONDecoder().decode(AgentSession.self, from: data)
        #expect(back == s)
    }

    private static let longOutput = (1...9_000).map { "linha \($0) do teste" }.joined(separator: "\n") + "\nFALHA_FINAL"

    @Test("acima do limite, as últimas linhas continuam disponíveis, com a saída inteira ou em partes", arguments: [false, true])
    func longOutputKeepsItsEnd(inParts: Bool) throws {
        var s = session()
        s.startActivity(ActivityItem(id: "c1", kind: .command, title: "swift test"))
        if inParts {
            var rest = Substring(Self.longOutput)
            while !rest.isEmpty {
                s.updateActivity(ActivityUpdate(id: "c1", outputDelta: String(rest.prefix(7_000))))
                rest = rest.dropFirst(7_000)
            }
        } else {
            s.updateActivity(ActivityUpdate(id: "c1", output: Self.longOutput, state: .failed))
        }
        // O aviso repetido de início não perde o fim.
        s.startActivity(ActivityItem(id: "c1", kind: .command, title: "swift test"))
        let item = try JSONDecoder().decode(ActivityItem.self, from: JSONEncoder().encode(s.activities[0]))
        #expect(item.outputTruncated && item.output.utf8.count <= ActivityItem.outputLimit && item.output.hasPrefix("linha 1 "))
        let end = try #require(item.finalOutput)
        #expect(end.hasPrefix("linha ") && end.hasSuffix("linha 9000 do teste\nFALHA_FINAL"))
        #expect(end.utf8.count <= ActivityItem.tailLimit)
    }

    @Test("sem o fim guardado ou sem uma linha inteira nele, o fim da saída é desconhecido")
    func unknownEnd() throws {
        var item = ActivityItem(id: "c1", kind: .command, title: "x", output: "curta")
        #expect(item.finalOutput == "curta")
        item.replaceOutput(String(repeating: "é", count: ActivityItem.outputLimit))
        #expect(item.outputTruncated && item.finalOutput == nil)
        item.replaceOutput(Self.longOutput)
        // Estado salvo por uma versão anterior.
        var saved = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(item)) as? [String: Any])
        #expect(saved.removeValue(forKey: "outputTail") != nil)
        let old = try JSONDecoder().decode(ActivityItem.self, from: JSONSerialization.data(withJSONObject: saved))
        #expect(old.outputTruncated && old.finalOutput == nil)
        item.replaceOutput("nova")
        #expect(item.finalOutput == "nova")
    }
}
