import Foundation

public struct LocalProject: Hashable, Sendable, Codable, Identifiable {
    public let id: ProjectID
    public var name: String
    public private(set) var workingDirectory: String
    /// `nil` só em estado gravado antes das cores ou com uma cor desconhecida; o controlador preenche ao restaurar.
    public var color: ProjectColor?
    /// Última vez que o usuário usou o projeto; `nil` sem uso conhecido.
    public var lastUsedAt: Date?

    public init(id: ProjectID = ProjectID(), directory: URL, name: String? = nil, color: ProjectColor? = nil) {
        let folder = directory.standardizedFileURL
        self.id = id
        let name = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.name = !name.isEmpty ? name : folder.lastPathComponent.isEmpty ? folder.path : folder.lastPathComponent
        self.workingDirectory = folder.path
        self.color = color
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(ProjectID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        workingDirectory = try c.decode(String.self, forKey: .workingDirectory)
        // Uma cor que esta versão não conhece não pode impedir a leitura das sessões.
        color = try? c.decodeIfPresent(ProjectColor.self, forKey: .color)
        lastUsedAt = try c.decodeIfPresent(Date.self, forKey: .lastUsedAt)
    }

    /// Último uso que as sessões guardadas mostram, para o estado gravado antes de `lastUsedAt`.
    /// Só contam a criação da sessão e as mensagens do usuário.
    public func lastUse(in sessions: [AgentSession]) -> Date? {
        sessions.lazy.filter { $0.projectID == id }.map { session in
            session.messages.lazy.filter { $0.role == .user }.map(\.createdAt).reduce(session.createdAt, max)
        }.max()
    }

    public mutating func move(to directory: URL) {
        workingDirectory = directory.standardizedFileURL.path
    }
}

extension [LocalProject] {
    /// Do usado mais recentemente ao mais antigo. Sem uso conhecido ficam no fim; empates mantêm a ordem original.
    public var byRecentUse: [LocalProject] {
        enumerated().sorted { a, b in
            let (first, second) = (a.element.lastUsedAt ?? .distantPast, b.element.lastUsedAt ?? .distantPast)
            return first == second ? a.offset < b.offset : first > second
        }.map(\.element)
    }
}

/// Formulário de um projeto. Num projeto novo, escolher a pasta sugere o nome, sem trocar o que o usuário escreveu.
public struct ProjectDraft: Hashable, Sendable {
    public var name: String
    public var color: ProjectColor?
    public private(set) var folder: URL?
    private let suggestsName: Bool

    public init(name: String = "", folder: URL? = nil, color: ProjectColor? = nil) {
        self.name = name
        self.folder = folder
        self.color = color
        suggestsName = true
    }

    /// Edição de um projeto que já existe: trocar a pasta mantém o nome.
    public init(project: LocalProject) {
        name = project.name
        folder = URL(fileURLWithPath: project.workingDirectory, isDirectory: true)
        color = project.color
        suggestsName = false
    }

    public var isComplete: Bool { folder != nil && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    public mutating func choose(_ folder: URL) {
        if suggestsName {
            let isSuggestion = name == self.folder.map { LocalProject(directory: $0).name }
            if isSuggestion || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                name = LocalProject(directory: folder).name
            }
        }
        self.folder = folder
    }
}
