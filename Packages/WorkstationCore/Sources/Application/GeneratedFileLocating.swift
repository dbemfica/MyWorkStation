import Domain
import Foundation

/// O que se sabe dos arquivos de um turno antes de olhar o disco.
public struct GeneratedFileSearch: Hashable, Sendable {
    /// Pasta da sessão.
    public var directory: String?
    /// Caminhos do diff do turno, relativos à raiz do repositório.
    public var changed: [String]
    /// Caminhos citados na resposta.
    public var mentioned: [String]
    /// Início do turno. Um arquivo só citado precisa ter mudado depois disso.
    public var startedAt: Date?

    public init(directory: String?, changed: [String], mentioned: [String], startedAt: Date?) {
        self.directory = directory
        self.changed = changed
        self.mentioned = mentioned
        self.startedAt = startedAt
    }
}

/// Localiza no disco os arquivos que o agente gerou.
public protocol GeneratedFileLocating: Sendable {
    func locate(_ search: GeneratedFileSearch) async -> [GeneratedFile]
    /// Caminho do diff → arquivo existente.
    func resolve(_ path: String, from directory: String?) async -> URL?
    func exists(_ path: String) -> Bool
}
