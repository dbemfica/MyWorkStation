import Foundation

public struct LocalProject: Hashable, Sendable, Codable, Identifiable {
    public let id: ProjectID
    public var name: String
    public let workingDirectory: String

    public init(id: ProjectID = ProjectID(), directory: URL, name: String? = nil) {
        let folder = directory.standardizedFileURL
        self.id = id
        let name = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.name = !name.isEmpty ? name : folder.lastPathComponent.isEmpty ? folder.path : folder.lastPathComponent
        self.workingDirectory = folder.path
    }
}

/// Formulário de um projeto novo. Escolher a pasta sugere o nome, sem trocar o que o usuário escreveu.
public struct ProjectDraft: Hashable, Sendable {
    public var name: String
    public private(set) var folder: URL?

    public init(name: String = "", folder: URL? = nil) {
        self.name = name
        self.folder = folder
    }

    public var isComplete: Bool { folder != nil && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    public mutating func choose(_ folder: URL) {
        let isSuggestion = name == self.folder.map { LocalProject(directory: $0).name }
        if isSuggestion || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            name = LocalProject(directory: folder).name
        }
        self.folder = folder
    }
}
