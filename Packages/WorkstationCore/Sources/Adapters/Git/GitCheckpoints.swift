import Foundation
import Application
import Domain

/// Pontos de restauração com o Git, sem tocar no índice, na branch nem no histórico do usuário:
/// os arquivos (inclusive não rastreados, respeitando o `.gitignore`) vão para um índice temporário,
/// viram uma árvore e um commit solto guardado numa referência privada (`refs/myworkstation/…`).
public struct GitCheckpoints: WorkspaceCheckpointPort {
    private let runner: any CommandRunning
    private let removeFile: @Sendable (String) throws -> Void
    private let copyFile: @Sendable (_ from: String, _ to: String) throws -> Void
    static let emptyTree = "4b825dc642cb6eb9a060e54bf8d69288fbee4904"
    static let message = "My Workstation: ponto de restauração"
    /// Sem isto, o Git escreve "relat\303\263rio.pdf" no lugar de um nome com acento, e o arquivo não é encontrado.
    static let plainPaths = ["GIT_CONFIG_COUNT": "1", "GIT_CONFIG_KEY_0": "core.quotePath", "GIT_CONFIG_VALUE_0": "false"]
    static let identity = [
        "GIT_AUTHOR_NAME": "My Workstation", "GIT_AUTHOR_EMAIL": "pontos@myworkstation.invalid",
        "GIT_COMMITTER_NAME": "My Workstation", "GIT_COMMITTER_EMAIL": "pontos@myworkstation.invalid",
    ]

    public init() {
        let locationOverrides: Set<String> = [
            "GIT_DIR", "GIT_WORK_TREE", "GIT_COMMON_DIR", "GIT_INDEX_FILE", "GIT_OBJECT_DIRECTORY",
            "GIT_ALTERNATE_OBJECT_DIRECTORIES", "GIT_NAMESPACE", "GIT_PREFIX",
        ]
        var environment = EnvironmentSanitizer.sanitize(ProcessInfo.processInfo.environment)
        environment["LC_ALL"] = "C"
        self.init(runner: ProcessRunner(environment: environment.filter { !locationOverrides.contains($0.key) }),
                  removeFile: { try FileManager.default.removeItem(atPath: $0) })
    }

    public init(runner: any CommandRunning, removeFile: @escaping @Sendable (String) throws -> Void,
                copyFile: @escaping @Sendable (_ from: String, _ to: String) throws -> Void = {
                    try FileManager.default.copyItem(atPath: $0, toPath: $1)
                }) {
        self.runner = runner
        self.copyFile = copyFile
        self.removeFile = removeFile
    }

    public func checkpoint(at directory: String, ref: String) async throws -> String? {
        guard let root = try await root(directory) else { return nil }
        let commit = try await snapshot(root)
        _ = try await git(["update-ref", ref, commit], at: root)
        return commit
    }

    public func diff(from: String, to: String?, at directory: String) async throws -> String {
        guard let root = try await root(directory) else { throw LocalGitError.missingRepository }
        let target: String
        if let to { target = to } else { target = try await snapshot(root) }
        return try await patch(from, target, at: root)
    }

    public func changes(since commit: String, at directory: String, ref: String) async throws -> WorkspaceStep? {
        guard let root = try await root(directory) else { return nil }
        let now = try await snapshot(root)
        let patch = try await patch(commit, now, at: root)
        // Sem mudança, o ponto anterior continua valendo.
        guard !patch.isEmpty else { return WorkspaceStep(commit: commit, root: root, patch: "") }
        _ = try await git(["update-ref", ref, now], at: root)
        return WorkspaceStep(commit: now, root: root, patch: patch)
    }

    public func uncommittedDiff(at directory: String) async throws -> String {
        guard let root = try await root(directory) else { throw LocalGitError.missingRepository }
        let base = try await head(root) ?? Self.emptyTree
        let now = try await snapshot(root)
        return try await patch(base, now, at: root)
    }

    public func restore(_ commit: String, at directory: String, backupRef: String) async throws {
        guard let root = try await root(directory) else { throw LocalGitError.missingRepository }
        let now = try await snapshot(root)
        _ = try await git(["update-ref", backupRef, now], at: root)
        let output = try await git(["diff", "--name-status", "-z", "--no-renames", commit, now, "--"], at: root)
        let fields = output.split(separator: "\0", omittingEmptySubsequences: true).map(String.init)
        var restore: [String] = []
        let rootURL = URL(fileURLWithPath: root).standardizedFileURL
        for pair in stride(from: 0, to: fields.count - 1, by: 2) {
            let status = fields[pair], path = fields[pair + 1]
            let file = rootURL.appendingPathComponent(path).standardizedFileURL
            // Só caminhos dentro do repositório.
            guard file.path.hasPrefix(rootURL.path + "/") else { continue }
            if status.hasPrefix("A") { try? removeFile(file.path) } else { restore.append(path) }
        }
        for start in stride(from: 0, to: restore.count, by: 200) {
            let chunk = Array(restore[start..<min(start + 200, restore.count)])
            _ = try await git(["restore", "--source=\(commit)", "--worktree", "--"] + chunk, at: root, timeout: 120)
        }
    }

    // MARK: Internos

    private func patch(_ from: String, _ to: String, at root: String) async throws -> String {
        try await git(["diff", "--no-color", "--no-ext-diff", "-M", from, to, "--"], at: root, environment: Self.plainPaths)
    }

    private func root(_ directory: String) async throws -> String? {
        let result = try await raw(["rev-parse", "--show-toplevel"], at: directory)
        guard result.exitCode == 0 else { return nil }
        return result.stdout.trimmingCharacters(in: .newlines)
    }

    private func head(_ root: String) async throws -> String? {
        let result = try await raw(["rev-parse", "--verify", "-q", "HEAD^{commit}"], at: root)
        guard result.exitCode == 0 else { return nil }
        return result.stdout.trimmingCharacters(in: .newlines)
    }

    /// Commit com o estado atual dos arquivos, sem referência.
    private func snapshot(_ root: String) async throws -> String {
        let gitDir = try await git(["rev-parse", "--absolute-git-dir"], at: root).trimmingCharacters(in: .newlines)
        let index = gitDir + "/myworkstation-\(UUID().uuidString).index"
        defer { try? removeFile(index) }
        let env = ["GIT_INDEX_FILE": index]
        let parent = try await head(root)
        if parent != nil {
            let reused = await reuseIndex(gitDir + "/index", as: index, at: root, environment: env)
            if !reused { _ = try await git(["read-tree", "HEAD"], at: root, environment: env) }
        }
        _ = try await git(["add", "-A", "--", "."], at: root, environment: env, timeout: 120)
        let tree = try await git(["write-tree"], at: root, environment: env).trimmingCharacters(in: .newlines)
        var args = ["commit-tree", tree]
        if let parent { args += ["-p", parent] }
        args += ["-m", Self.message]
        return try await git(args, at: root, environment: Self.identity).trimmingCharacters(in: .newlines)
    }

    /// Copia o índice do usuário para aproveitar as datas já conhecidas dos arquivos. Sem elas, `add -A` relê o
    /// repositório inteiro. `--reset` devolve o conteúdo ao do `HEAD`: o que está preparado no índice, inclusive um
    /// arquivo ignorado e adicionado à força, não entra no ponto por essa via.
    /// A cópia precisa manter a data do índice, que o Git usa para reconferir arquivos alterados no mesmo segundo.
    private func reuseIndex(_ source: String, as copy: String, at root: String, environment: [String: String]) async -> Bool {
        guard (try? copyFile(source, copy)) != nil else { return false }
        if let listing = try? await git(["ls-files", "-v", "-z"], at: root, environment: environment),
           !Self.hidesChanges(listing),
           (try? await git(["read-tree", "--reset", "HEAD"], at: root, environment: environment)) != nil {
            return true
        }
        try? removeFile(copy)
        return false
    }

    /// Letra minúscula (`assume-unchanged`) ou `S` (`skip-worktree`): o Git não confere o arquivo no disco.
    private static func hidesChanges(_ listing: String) -> Bool {
        listing.utf8.split(separator: 0).contains { entry in
            guard let tag = entry.first else { return false }
            return tag == UInt8(ascii: "S") || (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(tag)
        }
    }

    private func raw(_ arguments: [String], at directory: String, environment: [String: String] = [:],
                     timeout: Double = 30) async throws -> CommandResult {
        do {
            return try await runner.run("/usr/bin/git", ["--literal-pathspecs"] + arguments, workingDirectory: directory,
                                        timeout: timeout, environment: environment)
        } catch CommandError.notFound {
            throw LocalGitError.unavailable
        }
    }

    private func git(_ arguments: [String], at directory: String, environment: [String: String] = [:],
                     timeout: Double = 30) async throws -> String {
        let result = try await raw(arguments, at: directory, environment: environment, timeout: timeout)
        guard result.exitCode == 0 else { throw LocalGitError.failed }
        return result.stdout
    }
}
