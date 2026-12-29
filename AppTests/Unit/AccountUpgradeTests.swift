import AppKit
import Foundation
import Testing
import Domain
import Application
import Adapters
import TestSupport

/// Quem atualiza o app já está conectado: a conta existente vira a principal, sem novo login.
@MainActor
@Suite("Atualização para várias contas")
struct AccountUpgradeTests {
    private let claude = ConnectorID("claude-code")

    /// Estado como a versão anterior gravava: sem o cadastro de contas e sem conta nas seleções e no consumo.
    private func previousState(in folder: URL) throws -> SessionID {
        let selection = AgentSelection(providerID: claude, modelID: "opus")
        var session = AgentSession(title: "Conversa antiga", project: "Exemplo", selection: selection)
        session.messages = [Message(role: .user, text: "Oi", selection: selection), Message(role: .agent, text: "Olá", selection: selection)]
        session.providerSessionRef = "ref-antiga"
        session.usageRecords = [UsageRecord(runID: RunID("r"), providerID: claude, modelID: "opus", date: Date(timeIntervalSince1970: 1_800_000_000),
                                            usage: TokenUsage(inputTokens: 10, outputTokens: 5))]
        var preferences = Preferences()
        preferences.enabledConnectors = [claude.rawValue]
        preferences.lastSelection = selection
        preferences.favoriteModels = ["opus"]
        let store = JSONStateStore(directory: folder)
        try store.save(PersistedState(sessions: [session], selectedSessionID: session.id, preferences: preferences))
        let current = try JSONSerialization.jsonObject(with: Data(contentsOf: store.fileURL))
        let old = try JSONSerialization.data(withJSONObject: removing(["agentAccounts", "accountID"], from: current))
        #expect(!String(decoding: old, as: UTF8.self).contains("ccount"))
        try old.write(to: store.fileURL)
        return session.id
    }

    private func removing(_ keys: Set<String>, from value: Any) -> Any {
        if let object = value as? [String: Any] {
            return object.filter { !keys.contains($0.key) }.mapValues { removing(keys, from: $0) }
        }
        return (value as? [Any])?.map { removing(keys, from: $0) } ?? value
    }

    private func open(_ folder: URL) async -> (AppModel, FakeAccountAgent) {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let agent = FakeAccountAgent(id: claude.rawValue, displayName: "Claude Code")
        agent.runtime.models = [ModelDescriptor(id: "opus", providerID: claude, displayName: "Opus 5.6", vendor: "Anthropic",
                                                efforts: [], defaultEffort: nil, speeds: [], isDefault: true)]
        agent.signIn("pessoa@exemplo.test")
        let model = AppModel(options: LaunchOptions(uiTesting: true, storeDirectory: folder, agents: [agent]))
        await model.start()
        return (model, agent)
    }

    @Test("a conta já conectada vira a principal, sem login, confirmação nem aviso")
    func existingConnectionBecomesMain() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mw-atualizacao-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let id = try previousState(in: folder)
        // Na segunda abertura, a identidade já está registrada e continua valendo.
        for opening in 1...2 {
            let (model, agent) = await open(folder)
            let main = AgentAccountRef(claude, .main)
            #expect(model.recoveryWarning == nil)
            #expect(model.accounts.accounts(of: claude).map(\.name) == ["Principal"])
            #expect(model.accounts.state(main).isEstablished && model.accounts.block(main) == nil)
            #expect(!agent.calls.contains("connect"), "abrir o app não pode pedir login")
            let session = try #require(model.sessions.info(id))
            #expect(session.selection.account == main)
            #expect(model.accountNotice(for: session) == nil)
            #expect(model.authorLabel(session.selection) == "Claude Code · Opus 5.6")
            #expect(model.pickerAgents(of: agent.descriptor).map(\.detail) == [nil])
            #expect(model.preferences.favoriteModels == ["opus"])
            // A conversa antiga continua de onde parou.
            model.sessions.updateDraft(id, "Continue")
            #expect(model.sessions.send(id))
            try await TestModel.waitUntil("turno \(opening)") { !agent.runtime.requests.isEmpty }
            #expect(agent.runtime.requests.first?.providerSessionRef == "ref-antiga")
            agent.runtime.emit(.completed)
            await model.sessions.waitUntilIdle(id)
            #expect(await model.saver.drain())
        }
    }
}
