import Foundation
import Testing
import Domain
import Application
@testable import Adapters

@Suite("Armazenamento JSON versionado")
struct JSONStateStoreTests {
    func tempDir() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("mw-tests-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func emptyStoreLoadsNothing() throws {
        let store = JSONStateStore(directory: tempDir())
        #expect(store.load() == .empty)
    }

    @Test func roundTripsState() throws {
        let store = JSONStateStore(directory: tempDir())
        var prefs = Preferences()
        prefs.favoriteModels = ["gpt-5.5"]
        prefs.dictationLocale = "en-US"
        let session = AgentSession(title: "Revisar", project: "Portal", selection: AgentSelection(providerID: ConnectorID("codex"), modelID: "gpt-5.5"))
        let state = PersistedState(sessions: [session], selectedSessionID: session.id, preferences: prefs)
        try store.save(state)
        guard case .loaded(let loaded) = store.load() else { Issue.record("não carregou"); return }
        #expect(loaded.sessions.map(\.id) == [session.id])
        #expect(loaded.preferences.dictationLocale == "en-US")
        #expect(loaded.schemaVersion == PersistedState.currentSchemaVersion)
    }

    @Test func invalidDataIsBackedUpNotOverwrittenSilently() throws {
        let dir = tempDir()
        let store = JSONStateStore(directory: dir)
        try Data("{ quebrado".utf8).write(to: store.fileURL)
        guard case .recovered(let warning, let backup) = store.load() else { Issue.record("esperava recuperação"); return }
        #expect(!warning.isEmpty)
        #expect(FileManager.default.fileExists(atPath: backup.path))
        #expect(try Data(contentsOf: backup) == Data("{ quebrado".utf8))
    }

    @Test func newerSchemaIsNotDowngraded() throws {
        let dir = tempDir()
        let store = JSONStateStore(directory: dir)
        try Data(#"{"schemaVersion": 999, "sessions": []}"#.utf8).write(to: store.fileURL)
        guard case .recovered(let warning, _) = store.load() else { Issue.record("esperava recuperação"); return }
        #expect(warning.contains("999"))
    }

    @Test func migratesVersionZeroWithoutPreferences() throws {
        let dir = tempDir()
        let store = JSONStateStore(directory: dir)
        try Data(#"{"schemaVersion": 0, "sessions": [], "selectedSessionID": null}"#.utf8).write(to: store.fileURL)
        guard case .loaded(let state) = store.load() else { Issue.record("esperava migração"); return }
        #expect(state.schemaVersion == PersistedState.currentSchemaVersion)
        #expect(state.preferences.dictationLocale == "pt-BR")
    }
}
