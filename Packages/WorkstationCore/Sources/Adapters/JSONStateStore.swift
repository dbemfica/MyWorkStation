import Foundation
import Domain
import Application

/// Armazena o estado local (sessões, rascunhos, histórico, preferências) em JSON com versão de esquema.
/// Dados inválidos nunca são sobrescritos em silêncio: são copiados para um backup e o usuário é avisado.
public struct JSONStateStore: PersistencePort {
    public let directory: URL
    public var fileURL: URL { directory.appendingPathComponent("state.json") }

    public init(directory: URL) { self.directory = directory }

    public static func applicationSupport(bundleID: String = "local.myworkstation.app") -> JSONStateStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return JSONStateStore(directory: base.appendingPathComponent(bundleID, isDirectory: true))
    }

    private struct VersionProbe: Decodable { let schemaVersion: Int? }

    public func load() -> PersistenceLoadResult {
        guard let data = try? Data(contentsOf: fileURL) else { return .empty }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let probe = try? decoder.decode(VersionProbe.self, from: data) else {
            return recover(data, warning: AppText("adapters.theLocalDataIsCorruptedAnd", "Os dados locais estão corrompidos e não puderam ser lidos."))
        }
        let version = probe.schemaVersion ?? 0
        if version > PersistedState.currentSchemaVersion {
            return recover(data, warning: AppText("adapters.theLocalDataUsesSchemaVersion", "Os dados locais usam o esquema \(version), mais novo que o suportado (\(PersistedState.currentSchemaVersion)).", version, PersistedState.currentSchemaVersion))
        }
        do {
            var state = try decoder.decode(PersistedState.self, from: data)
            state.schemaVersion = PersistedState.currentSchemaVersion
            return .loaded(state)
        } catch {
            return recover(data, warning: AppText("adapters.theLocalDataDoesntMatchThe", "Os dados locais não correspondem ao formato esperado."))
        }
    }

    public func save(_ state: PersistedState) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(state).write(to: fileURL, options: .atomic)
    }

    private func recover(_ data: Data, warning: AppText) -> PersistenceLoadResult {
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let backup = directory.appendingPathComponent("state.backup-\(stamp).json")
        try? data.write(to: backup, options: .atomic)
        try? FileManager.default.removeItem(at: fileURL)
        return .recovered(warning: .joined([warning, AppText("persistence.backupKept", "Uma cópia foi guardada em \(backup.lastPathComponent).", backup.lastPathComponent)]), backup: backup)
    }
}
