import Foundation
import Testing
import Domain
@testable import Application

@Suite("Restauração de estado")
struct RestoreTests {
    @Test func runningSessionsRestoreAsPausedWithoutReplaying() {
        var running = AgentSession(title: "A", project: "P", selection: AgentSelection(providerID: ConnectorID("codex"), modelID: "m"))
        running.status = .running
        var waiting = running
        waiting.id = SessionID()
        waiting.status = .awaitingAction
        let snapshot = PersistedState(sessions: [running, waiting], selectedSessionID: running.id, preferences: .init())
        let restored = snapshot.preparedForRestore()
        #expect(restored.sessions.allSatisfy { $0.status == .paused })
        #expect(restored.sessions.allSatisfy { $0.messages.last?.role == .system })
    }

    @Test func preferencesDefaults() {
        let prefs = Preferences()
        #expect(prefs.dictationLocale == "pt-BR")
        #expect(prefs.sidebarWidth == 232)
        #expect(prefs.enabledConnectors.isEmpty)
    }
}

@Suite("Fase 6: painel direito nas preferências")
struct SidePanelPreferencesTests {
    @Test("preferências antigas, sem painel, abrem com painéis vazios")
    func legacyDecode() throws {
        let prefs = try JSONDecoder().decode(Preferences.self, from: Data("{}".utf8))
        #expect(prefs.sidePanels.isEmpty)
    }

    @Test("o painel de cada sessão sobrevive à codificação")
    func roundTrip() throws {
        var prefs = Preferences()
        var panel = SidePanelState()
        panel.open(.terminal)
        prefs.sidePanels[UUID().uuidString] = panel
        let decoded = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(prefs))
        #expect(decoded.sidePanels == prefs.sidePanels)
    }
}
