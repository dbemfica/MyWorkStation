import Foundation

public struct LocalProject: Hashable, Sendable, Codable, Identifiable {
    public let id: ProjectID
    public var name: String
    public private(set) var workingDirectory: String
    /// `nil` só em estado gravado antes das cores ou com uma cor desconhecida; o controlador preenche ao restaurar.
    public var color: ProjectColor?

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
    }

    public mutating func move(to directory: URL) {
        workingDirectory = directory.standardizedFileURL.path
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
