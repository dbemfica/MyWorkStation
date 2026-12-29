import AppKit
import Foundation
import Testing
import Domain
import Application
import TestSupport

@MainActor
@Suite("Contas na tela Uso")
struct UsageAccountsTests {
    private func make() async -> (AppModel, FakeAccountAgent, FakeAccountAgent) {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let agents = [FakeAccountAgent(id: "claude-code", displayName: "Claude Code"), FakeAccountAgent(id: "codex", displayName: "Codex")]
        for agent in agents {
            agent.runtime.models = [ModelDescriptor(id: "m", providerID: agent.providerID, displayName: "M", vendor: "V", efforts: [],
                                                    defaultEffort: nil, speeds: [], isDefault: true)]
            agent.signIn("pessoal@exemplo.test")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mw-uso-\(UUID().uuidString)")
        let model = AppModel(options: LaunchOptions(uiTesting: true, storeDirectory: folder, agents: agents))
        await model.start()
        for agent in agents { await model.connectors.run(.connect, on: agent.providerID) }
        await model.reloadCatalog()
        return (model, agents[0], agents[1])
    }

    private func add(_ name: String, to agent: FakeAccountAgent, in model: AppModel) async throws -> (AgentAccountRef, FakeAccountAgent) {
        let ref = try await model.accounts.add(to: agent.providerID, name: name)
        let child = try #require(model.accounts.connector(ref) as? FakeAccountAgent)
        child.signIn("\(name.lowercased())@exemplo.test")
        await model.accounts.run(.connect, on: ref)
        await model.reloadCatalog()
        return (ref, child)
    }

    private func window(_ used: Double) -> [UsageLimitWindow] { [UsageLimitWindow(id: "5h", label: "5 horas", usedFraction: used, resetsAt: nil)] }

    @Test("com uma conta só não há filtro nem nome de conta")
    func singleAccount() async throws {
        let (model, claude, _) = await make()
        let report = model.sessions.usageReport()
        let main = AgentAccountRef(claude.providerID, .main)
        #expect(model.usageFilters(report).isEmpty)
        #expect(model.usageAccounts(of: claude.providerID).map(\.ref) == [main])
        #expect(model.usageAccountName(main) == nil)
        #expect(model.usageLabel(claude.providerID, account: nil) == "Claude Code")
    }

    @Test("cada conta conectada tem a própria cota, mesmo sem conversa")
    func accountsWithQuota() async throws {
        let (model, claude, _) = await make()
        let (work, child) = try await add("Empresa", to: claude, in: model)
        claude.setUsage(windows: window(0.3))
        child.setUsage(windows: window(0.7))
        await model.refreshUsage()
        let refs = model.usageAccounts(of: claude.providerID).map(\.ref)
        #expect(refs == [AgentAccountRef(claude.providerID, .main), work])
        #expect(refs.map { model.sessions.usage(of: $0).windows?.first?.usedFraction } == [0.3, 0.7])
        #expect(refs.map(model.usageAccountName) == ["Principal", "Empresa"])
        #expect(model.localUsageNote(work, report: model.sessions.usageReport()) == "Neste app: sem atividade")
        let labels = model.usageFilters(model.sessions.usageReport()).map(\.label)
        #expect(labels == ["Todas as contas", "Claude Code · Principal", "Claude Code · Empresa", "Codex"])
    }

    @Test("o agente continua na tela quando só a conta adicional está conectada, e a desconectada não é consultada")
    func onlyConnectedAccountsAreRead() async throws {
        let (model, claude, _) = await make()
        let (work, _) = try await add("Empresa", to: claude, in: model)
        await model.connectors.run(.disconnect, on: claude.providerID)
        #expect(model.usageAgents.map(\.id).contains(claude.providerID))
        #expect(model.usageRefs.contains(work))
        #expect(!model.usageRefs.contains(AgentAccountRef(claude.providerID, .main)))
        await model.runAccount(.disconnect, on: work)
        #expect(!model.usageAgents.map(\.id).contains(claude.providerID))
    }

    @Test("trocar o login descarta a cota; a conta removida continua identificada no filtro")
    func identityAndRemoval() async throws {
        let (model, claude, _) = await make()
        let (work, child) = try await add("Empresa", to: claude, in: model)
        child.setUsage(windows: window(0.7))
        await model.refreshUsage()
        let id = try #require(model.sessions.selectedSessionID)
        model.sessions.setSelection(id, AgentSelection(providerID: work.providerID, accountID: work.accountID, modelID: "m"))
        model.sessions.updateDraft(id, "Oi")
        model.sessions.send(id)
        await child.runtime.waitForRequests(1)
        child.runtime.emit(.usageUpdated(TokenUsage(inputTokens: 800)))
        child.runtime.emit(.completed)
        await model.sessions.waitUntilIdle(id)
        child.signIn("outra@exemplo.test")
        await model.accounts.recheck()
        #expect(model.sessions.usage(of: work).windows == nil)
        #expect(!model.usageRefs.contains(work))
        await model.removeAccount(work)
        #expect(model.usageAccounts(of: claude.providerID).count == 1)
        let report = model.sessions.usageReport()
        #expect(model.usageFilters(report).contains(UsageFilterOption(filter: .account(work), label: "Claude Code · Empresa (removida)")))
        #expect(model.sessions.usageReport(filter: .account(work)).total.totalTokens == 800)
        #expect(model.usageLabel(work.providerID, account: work.accountID) == "Claude Code · Empresa (removida)")
        #expect(model.usageLabel(work.providerID, account: nil) == "Claude Code · Sem conta identificada")
    }

    @Test("o total do OpenCode é apresentado como histórico local, e não como total da conta")
    func localHistory() async {
        let (model, claude, codex) = await make()
        claude.runtime.capabilities.accountTokens = true
        claude.runtime.capabilities.accountTokensAreLocal = true
        codex.runtime.capabilities.accountTokens = true
        let totals = [AccountTokenTotal(label: "Total", tokens: 1_200)]
        claude.setUsage(windows: nil, tokens: totals)
        codex.setUsage(windows: nil, tokens: totals)
        await model.refreshUsage()
        #expect(model.accountTokensNote(AgentAccountRef(claude.providerID, .main)) == "No histórico local da CLI: total 1,2 mil tokens")
        #expect(model.accountTokensNote(AgentAccountRef(codex.providerID, .main)) == "Na conta: total 1,2 mil tokens")
    }
}
