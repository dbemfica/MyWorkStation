import Foundation
import Domain
import Application

/// Arquivos do projeto para o menu `@`: o que o Git conhece ou, fora de um repositório, a varredura da pasta.
public struct LocalProjectFiles: ProjectFilesPort {
    private static let skipped: Set<String> = [".git", ".build", "node_modules", "DerivedData", ".DS_Store"]
    private let runner: any CommandRunning

    public init() {
        // Variáveis do Git herdadas apontariam para outro repositório.
        let environment = EnvironmentSanitizer.sanitize(ProcessInfo.processInfo.environment).filter { !$0.key.hasPrefix("GIT_") }
        self.init(runner: ProcessRunner(environment: environment))
    }

    public init(runner: any CommandRunning) { self.runner = runner }

    public func files(in directory: String) async throws -> [String] {
        guard let known = await git(["--cached", "--others", "--exclude-standard"], in: directory) else {
            return try await Self.scan(directory)
        }
        let deleted = Set(await git(["--deleted"], in: directory) ?? [])
        var seen = deleted
        return known.filter { seen.insert($0).inserted }
    }

    private func git(_ options: [String], in directory: String) async -> [String]? {
        guard let result = try? await runner.run("/usr/bin/git", ["ls-files"] + options + ["-z"], workingDirectory: directory, timeout: 15),
              result.exitCode == 0 else { return nil }
        return result.stdout.split(separator: "\0").map(String.init)
    }

    @concurrent private static func scan(_ directory: String) async throws -> [String] {
        var found: [String] = []
        // Em largura: com o limite, ficam os itens mais próximos da raiz.
        var folders = [""]
        var next = 0
        while next < folders.count, found.count < ProjectFileIndex.defaultLimit {
            try Task.checkCancellation()
            let folder = folders[next]
            next += 1
            let items = (try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: directory + "/" + folder),
                                                                      includingPropertiesForKeys: [.isDirectoryKey])) ?? []
            for item in items where !skipped.contains(item.lastPathComponent) {
                // Um link para uma pasta não conta como pasta, então a varredura não entra em ciclos.
                let isDirectory = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                let path = folder + item.lastPathComponent + (isDirectory ? "/" : "")
                found.append(path)
                if isDirectory { folders.append(path) }
            }
        }
        return found
    }
}
