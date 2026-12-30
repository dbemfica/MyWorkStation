import Application
import Domain
import Foundation

public struct GeneratedFileLocator: GeneratedFileLocating {
    public init() {}

    @concurrent public func locate(_ search: GeneratedFileSearch) async -> [GeneratedFile] {
        let folder = search.directory.map { URL(fileURLWithPath: $0, isDirectory: true) }
        let root = folder.flatMap(Self.repositoryRoot)
        var seen: Set<String> = []
        var found: [GeneratedFile] = []
        func add(_ path: String, bases: [URL?], changedSince: Date?) {
            guard found.count < GeneratedFiles.limit,
                  let file = Self.file(path, bases: bases, changedSince: changedSince),
                  seen.insert(file.path).inserted else { return }
            // Lido aqui, fora da thread principal, para a conversa reservar o espaço antes de a imagem chegar.
            let size = file.isImage ? ImageThumbnail.pixelSize(of: .file(path: file.path, byteCount: file.byteCount)) : nil
            found.append(GeneratedFile(path: file.path, byteCount: file.byteCount, pixelSize: size))
        }
        for path in search.changed { add(path, bases: [root, folder], changedSince: nil) }
        if let start = search.startedAt {
            // Folga de um segundo: há sistemas de arquivos que arredondam a data.
            for path in search.mentioned { add(path, bases: [folder, root], changedSince: start.addingTimeInterval(-1)) }
        }
        return found
    }

    @concurrent public func resolve(_ path: String, from directory: String?) async -> URL? {
        let folder = directory.map { URL(fileURLWithPath: $0, isDirectory: true) }
        return Self.file(path, bases: [folder.flatMap(Self.repositoryRoot), folder], changedSince: nil)
            .map { URL(fileURLWithPath: $0.path) }
    }

    public func exists(_ path: String) -> Bool { Self.file(path, bases: [], changedSince: nil) != nil }

    private static func file(_ path: String, bases: [URL?], changedSince: Date?) -> GeneratedFile? {
        let expanded = (path as NSString).expandingTildeInPath
        let candidates = expanded.hasPrefix("/") ? [URL(fileURLWithPath: expanded)]
            : bases.compactMap { $0?.appendingPathComponent(expanded) }
        for url in candidates.map({ $0.standardizedFileURL.resolvingSymlinksInPath() }) {
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey, .creationDateKey]),
                  values.isRegularFile == true else { continue }
            if let changedSince {
                // Uma cópia pode manter a data de modificação do original; a de criação é a do arquivo novo.
                let dates = [values.contentModificationDate, values.creationDate].compactMap { $0 }
                guard dates.contains(where: { $0 >= changedSince }) else { continue }
            }
            return GeneratedFile(path: url.path, byteCount: values.fileSize ?? 0)
        }
        return nil
    }

    /// Primeira pasta acima com `.git`, que numa worktree é um arquivo.
    private static func repositoryRoot(_ folder: URL) -> URL? {
        var current = folder.standardizedFileURL
        while true {
            if FileManager.default.fileExists(atPath: current.appendingPathComponent(".git").path) { return current }
            let parent = current.deletingLastPathComponent().standardizedFileURL
            guard parent.path != current.path, current.path != "/" else { return nil }
            current = parent
        }
    }
}
