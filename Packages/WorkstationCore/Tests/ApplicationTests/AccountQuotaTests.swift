import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

@MainActor
@Suite("Cota e consumo por conta")
struct AccountQuotaTests {
    private func window(_ used: Double) -> [UsageLimitWindow] { [UsageLimitWindow(id: "5h", label: "5 horas", usedFraction: used, resetsAt: nil)] }

    /// Segura uma leitura até o teste liberar.
    private actor Gate {
        private var open = false
        private var waiting: [CheckedContinuation<Void, Never>] = []
        func wait() async { if !open { await withCheckedContinuation { waiting.append($0) } } }
        func release() { open = true; waiting.forEach { $0.resume() }; waiting = [] }
    }

    @Test("cada conta mostra a própria janela, mesmo com respostas fora de ordem")
    func outOfOrder() async throws {
        let f = await AccountsFixture()
        let (b, child) = try await f.add()
        f.main.setUsage(windows: window(0.3))
        child.setUsage(windows: window(0.7))
        let gate = Gate()
        f.main.holdUsage { await gate.wait() }
        let slow = Task { await f.sessions.refreshUsage(accounts: [f.mainRef, b]) }
        await f.settle { f.sessions.usage(of: b).windows != nil }
        #expect(f.sessions.usage(of: f.mainRef).isLoading)
        #expect(!f.sessions.usage(of: b).isLoading)
        // Uma leitura mais nova termina antes: a antiga não a substitui.
        f.main.holdUsage(nil)
        f.main.setUsage(windows: window(0.4))
        await f.sessions.refreshUsage(accounts: [f.mainRef])
        f.main.setUsage(windows: window(0.1))
        await gate.release()
        await slow.value
        #expect(f.sessions.usage(of: f.mainRef).windows?.first?.usedFraction == 0.4)
        #expect(f.sessions.usage(of: b).windows?.first?.usedFraction == 0.7)
        #expect(f.sessions.usageLimits[f.agent]?.windows.first?.usedFraction == 0.4)
        #expect(!f.sessions.usage(of: f.mainRef).isLoading)
    }

    @Test("a cota que chega durante um turno vai para a conta do turno")
    func turnEvents() async throws {
        let f = await AccountsFixture()
        let (b, child) = try await f.add()
        let id = f.session(b)
        f.sessions.send(id)
        await child.runtime.waitForRequests(1)
        child.runtime.emit(.usageLimitsUpdated(window(0.6)))
        await f.settle { f.sessions.usage(of: b).windows != nil }
        #expect(f.sessions.usage(of: f.mainRef).windows == nil)
        await f.finish(id, child.runtime, run: "r")
    }

    @Test("falha mantém a última leitura marcada como desatualizada, e login trocado a descarta")
    func failureAndIdentity() async throws {
        let f = await AccountsFixture()
        let (b, child) = try await f.add()
        await f.sessions.refreshUsage(accounts: [b])
        #expect(f.sessions.quotaNotice(b) == "Não foi possível ler a cota agora.")
        child.setUsage(windows: window(0.7))
        await f.sessions.refreshUsage(accounts: [b])
        #expect(f.sessions.quotaNotice(b) == nil)
        child.setUsage(windows: nil)
        await f.sessions.refreshUsage(accounts: [b])
        #expect(f.sessions.usage(of: b).windows?.first?.usedFraction == 0.7)
        #expect(f.sessions.quotaNotice(b) == "Não foi possível atualizar a cota: o valor pode estar desatualizado.")
        // Uma leitura do login antigo, ainda em andamento, também não volta.
        let gate = Gate()
        child.setUsage(windows: window(0.9))
        child.holdUsage { await gate.wait() }
        let old = Task { await f.sessions.refreshUsage(accounts: [b]) }
        await f.settle { f.sessions.usage(of: b).isLoading }
        f.accounts.onIdentityChange = { [weak sessions = f.sessions] in sessions?.forgetUsage($0) }
        child.signIn("outra@exemplo.test")
        await f.accounts.recheck()
        #expect(f.sessions.usage(of: b) == AccountUsage())
        await gate.release()
        await old.value
        #expect(f.sessions.usage(of: b) == AccountUsage())
    }

    // MARK: Relatório

    private let day = Date(timeIntervalSince1970: 1_790_000_000)

    private func record(_ run: String, _ provider: String, _ account: AccountID?, _ tokens: Int, model: String = "m", day offset: Double = 0) -> UsageRecord {
        UsageRecord(runID: RunID(run), providerID: ConnectorID(provider), accountID: account, modelID: model,
                    date: day.addingTimeInterval(offset * 86_400), usage: TokenUsage(inputTokens: tokens))
    }

    @Test("o filtro usa os registros: totais, dias, modelos e sessões só da conta")
    func filter() {
        let b = AccountID("b"), agent = ConnectorID("a")
        var one = AgentSession(title: "Uma", project: "P", selection: AgentSelection(providerID: ConnectorID("z"), modelID: "m"))
        one.recordUsage(record("1", "a", .main, 1_200))
        one.recordUsage(record("2", "z", .main, 50, model: "z"))
        var two = AgentSession(title: "Outra", project: "P", selection: AgentSelection(providerID: agent, accountID: b, modelID: "n"))
        two.recordUsage(record("3", "a", b, 800, model: "n", day: 1))
        two.recordUsage(record("4", "a", nil, 5))
        let all = UsageReport(sessions: [one, two])
        #expect(all.total.totalTokens == 2_055)
        #expect(all.usage(of: agent, account: .main).totalTokens == 1_200)
        // A conversa que usou dois agentes aparece dividida, com o agente de cada parte.
        #expect(all.bySession.filter { $0.sessionID == one.id }.map(\.providerID) == [agent, ConnectorID("z")])
        #expect(Set(all.bySession.map(\.id)).count == 4)
        #expect(all.hasUnidentified)
        let onlyB = UsageReport(sessions: [one, two], filter: .account(AgentAccountRef(agent, b)))
        #expect(onlyB.total.totalTokens == 800)
        #expect(onlyB.byDay.count == 1)
        #expect(onlyB.byModel.map(\.modelID) == ["n"])
        #expect(onlyB.bySession.map(\.title) == ["Outra"])
        let old = UsageReport(sessions: [one, two], filter: .unidentified)
        #expect(old.total.totalTokens == 5)
        #expect(all.hasUsage(of: AgentAccountRef(agent, b)))
        #expect(!all.hasUsage(of: AgentAccountRef(agent, AccountID("c"))))
    }

    @Test("alternar o filtro não refaz o relatório que já existe")
    func filterCache() async throws {
        let f = await AccountsFixture()
        let id = f.session(f.mainRef)
        f.sessions.send(id)
        await f.main.runtime.waitForRequests(1)
        f.main.runtime.emit(.usageUpdated(TokenUsage(inputTokens: 10)))
        await f.finish(id, f.main.runtime, run: "r")
        let filter = UsageReport.Filter.account(f.mainRef)
        #expect(f.sessions.usageReport().total.totalTokens == 10)
        #expect(f.sessions.usageReport(filter: filter).total.totalTokens == 10)
        let builds = f.sessions.usageReportBuilds
        _ = f.sessions.usageReport()
        _ = f.sessions.usageReport(filter: filter)
        #expect(f.sessions.usageReportBuilds == builds)
    }
}
