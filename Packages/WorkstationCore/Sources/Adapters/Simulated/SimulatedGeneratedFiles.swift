import Application
import Domain
import Foundation

/// Trata todo caminho como um arquivo existente, sem ler o disco.
public struct SimulatedGeneratedFiles: GeneratedFileLocating {
    public init() {}

    public func locate(_ search: GeneratedFileSearch) async -> [GeneratedFile] {
        (search.changed + search.mentioned).prefix(GeneratedFiles.limit).map {
            GeneratedFile(path: Self.url($0, search.directory).path, byteCount: 2048)
        }
    }

    public func resolve(_ path: String, from directory: String?) async -> URL? { Self.url(path, directory) }
    public func exists(_ path: String) -> Bool { true }

    private static func url(_ path: String, _ directory: String?) -> URL {
        path.hasPrefix("/") ? URL(fileURLWithPath: path) : URL(fileURLWithPath: directory ?? "/simulado").appendingPathComponent(path)
    }
}
