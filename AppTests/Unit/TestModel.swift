import AppKit
import Testing
import Domain
import Application

/// `AppModel` com conectores simulados e armazenamento temporário, sem tela.
@MainActor
enum TestModel {
    static let agent = ConnectorID("simulated-agent")
    static let service = ConnectorID("simulated-service")
    static let teams = ConnectorID("teams")

    static func make(connecting connectors: ConnectorID...) async -> AppModel {
        // O app consulta `NSApp`, que só existe depois do primeiro acesso a `shared`.
        NSApplication.shared.setActivationPolicy(.prohibited)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mw-unit-\(UUID().uuidString)")
        let model = AppModel(options: LaunchOptions(uiTesting: true, simulated: true, storeDirectory: folder))
        await model.start()
        for id in connectors { await model.connectors.run(.connect, on: id) }
        await model.reloadCatalog()
        await model.refreshInbox()
        return model
    }

    /// Espera uma tarefa do app terminar, sem atraso fixo.
    static func waitUntil(_ what: Comment, timeout: Duration = .seconds(5), sourceLocation: SourceLocation = #_sourceLocation,
                          _ condition: () -> Bool) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while !condition() {
            try #require(clock.now < deadline, what, sourceLocation: sourceLocation)
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    /// Envia o texto pela sessão selecionada e espera o turno terminar.
    static func send(_ text: String, in model: AppModel) async throws -> SessionID {
        let id = try #require(model.sessions.selectedSessionID)
        model.sessions.updateDraft(id, text)
        model.send()
        await model.sessions.waitUntilIdle(id)
        #expect(model.sessions.session(id)?.status == .completed, "o turno “\(text)” deveria terminar")
        return id
    }
}
