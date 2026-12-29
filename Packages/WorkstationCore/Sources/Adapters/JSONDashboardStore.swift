import Foundation
import Domain
import Application

/// Cache do Dashboard num arquivo próprio, fora do `state.json`, que é regravado inteiro a cada mudança nas sessões.
/// Um arquivo ilegível ou de outra versão é descartado: os dados voltam na próxima leitura.
public actor JSONDashboardStore: DashboardStore {
    private struct File: Codable {
        /// 2: os itens passaram a guardar as tags. O arquivo anterior é descartado e lido de novo.
        static let currentVersion = 2
        var version = Self.currentVersion
        var snapshots: [String: DashboardSnapshot]
    }

    private let directory: URL
    private var fileURL: URL { directory.appendingPathComponent("dashboard.json") }

    public init(directory: URL) { self.directory = directory }

    public func load() -> [ConnectorID: DashboardSnapshot] {
        guard let data = try? Data(contentsOf: fileURL), let file = try? JSONDecoder().decode(File.self, from: data),
              file.version == File.currentVersion else { return [:] }
        return Dictionary(uniqueKeysWithValues: file.snapshots.map { (ConnectorID($0.key), $0.value) })
    }

    public func save(_ snapshots: [ConnectorID: DashboardSnapshot]) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = File(snapshots: Dictionary(uniqueKeysWithValues: snapshots.map { ($0.key.rawValue, $0.value) }))
        try? JSONEncoder().encode(file).write(to: fileURL, options: .atomic)
    }
}
