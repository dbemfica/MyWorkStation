import Foundation
import Testing
import Domain
@testable import Adapters

/// Gravação do lado direito do diff, com executor simulado e arquivos numa pasta temporária do teste.
@Suite("Git local: edição pelo diff")
struct LocalGitEditTests {
    private let runner = ScriptedGitRunner([])
    private let change = GitChange(path: "a.sh", group: .pending, code: "M")
    private let patch = "--- a/a.sh\n+++ b/a.sh\n@@ -1,2 +1,3 @@\n um\n+novo\n dois\n"

    private func inFolder(_ text: String, _ body: (LocalGit, URL) async throws -> Void) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mw-edit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data(text.utf8).write(to: folder.appendingPathComponent("a.sh"))
        try await body(LocalGit(runner: runner), folder)
    }

    private func text(_ folder: URL) throws -> String { try String(contentsOf: folder.appendingPathComponent("a.sh"), encoding: .utf8) }

    @Test("grava só no arquivo local, sem tocar no índice, e mantém a permissão de execução")
    func writes() async throws {
        try await inFolder("um\nnovo\ndois\ntrês\n") { git, folder in
            let path = folder.appendingPathComponent("a.sh").path
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
            try await git.edit(change, hunks: [0: "um\ndois"], from: patch, at: folder.path)
            let saved = try text(folder)
            #expect(saved == "um\ndois\ntrês\n")
            let attributes = try FileManager.default.attributesOfItem(atPath: path)
            #expect(attributes[.posixPermissions] as? Int == 0o755)
            #expect(await runner.commands().isEmpty)
        }
    }

    @Test("trecho que mudou no disco não é gravado")
    func stale() async throws {
        try await inFolder("um\noutro\ndois\n") { git, folder in
            await #expect(throws: LocalGitError.staleDiff) { try await git.edit(change, hunks: [0: "um"], from: patch, at: folder.path) }
            let saved = try text(folder)
            #expect(saved == "um\noutro\ndois\n")
        }
    }

    @Test("alteração preparada, em conflito ou excluída é recusada", arguments: [
        GitChange(path: "a.sh", group: .staged, code: "M"), GitChange(path: "a.sh", group: .conflict, code: "U"),
        GitChange(path: "a.sh", group: .pending, code: "D"),
    ])
    func refused(change: GitChange) async throws {
        try await inFolder("um\nnovo\ndois\n") { git, folder in
            await #expect(throws: LocalGitError.failed) { try await git.edit(change, hunks: [0: "um"], from: patch, at: folder.path) }
            let saved = try text(folder)
            #expect(saved == "um\nnovo\ndois\n")
        }
    }

    @Test("link simbólico e caminho fora do repositório são recusados", arguments: ["link.sh", "../fora.sh"])
    func outside(path: String) async throws {
        try await inFolder("um\nnovo\ndois\n") { git, folder in
            try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("link.sh"), withDestinationURL: folder.appendingPathComponent("a.sh"))
            let change = GitChange(path: path, group: .pending, code: "M")
            await #expect(throws: LocalGitError.unsupportedEdit) { try await git.edit(change, hunks: [0: "um"], from: patch, at: folder.path) }
            let saved = try text(folder)
            #expect(saved == "um\nnovo\ndois\n")
        }
    }
}
