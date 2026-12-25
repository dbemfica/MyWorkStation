import Testing
import Domain
@testable import Adapters

/// A consulta periódica roda a cada poucos segundos: um processo por repositório e nenhuma trava.
@Suite("Consulta do Git em segundo plano")
struct LocalGitBackgroundTests {
    private func git(files: [String: String?]) -> (LocalGit, ScriptedGitRunner) {
        let runner = ScriptedGitRunner([(["rev-parse", "--verify"], ScriptedGitRunner.fail(1))])
        let metadata = GitMetadataFiles(exists: { files.keys.contains($0) }, read: { files[$0] ?? nil })
        return (LocalGit(runner: runner, metadata: metadata), runner)
    }

    @Test("a consulta periódica não pede a trava do índice; a pedida pelo usuário continua podendo atualizar")
    func backgroundStatusTakesNoLock() async throws {
        let (git, runner) = git(files: [:])
        _ = try await git.backgroundStatus(at: "/r")
        _ = try await git.status(at: "/r")
        let commands = await runner.commands()
        #expect(commands.count == 2)
        #expect(commands.first?.starts(with: ["--no-optional-locks", "status"]) == true)
        #expect(commands.last?.first == "status")
    }

    @Test("a operação em andamento sai dos arquivos do .git, sem processo", arguments: [
        ("MERGE_HEAD", GitOperation.merge), ("REBASE_HEAD", .rebase), ("CHERRY_PICK_HEAD", .cherryPick),
    ])
    func operationComesFromFiles(file: String, expected: GitOperation) async throws {
        let (git, runner) = git(files: ["/r/.git": nil, "/r/.git/HEAD": "ref: refs/heads/main\n", "/r/.git/\(file)": "abc\n"])
        #expect(try await git.operation(at: "/r") == expected)
        #expect(await runner.calls.isEmpty)
    }

    @Test("sem operação em andamento também não há processo")
    func noOperationNeedsNoProcess() async throws {
        let (git, runner) = git(files: ["/r/.git": nil, "/r/.git/HEAD": "ref: refs/heads/main\n"])
        #expect(try await git.operation(at: "/r") == nil)
        #expect(await runner.calls.isEmpty)
    }

    @Test("numa worktree, o arquivo .git aponta a pasta certa", arguments: ["/main/.git/worktrees/w", "../main/.git/worktrees/w"])
    func linkedWorktree(path: String) async throws {
        let (git, runner) = git(files: ["/w/.git": "gitdir: \(path)\n", "/main/.git/worktrees/w/HEAD": "ref: refs/heads/w\n",
                                        "/main/.git/worktrees/w/MERGE_HEAD": "abc\n"])
        #expect(try await git.operation(at: "/w") == .merge)
        #expect(await runner.calls.isEmpty)
    }

    @Test("repositório com reftable ou sem .git legível pergunta ao Git", arguments: [true, false])
    func unknownLayoutAsksGit(reftable: Bool) async throws {
        let files: [String: String?] = reftable ? ["/r/.git": nil, "/r/.git/HEAD": "ref: refs/heads/.invalid\n", "/r/.git/reftable": nil] : [:]
        let (git, runner) = git(files: files)
        #expect(try await git.operation(at: "/r") == nil)
        #expect(await runner.calls.count == 4)
    }

    @Test("com reftable, a reversão em andamento vem da resposta do Git")
    func revertInReftable() async throws {
        let runner = ScriptedGitRunner([(["rev-parse", "--verify", "--quiet", "REVERT_HEAD"], ScriptedGitRunner.ok("abc\n")),
                                        (["rev-parse", "--verify"], ScriptedGitRunner.fail(1))])
        let git = LocalGit(runner: runner, metadata: GitMetadataFiles(exists: { _ in false }, read: { _ in nil }))
        #expect(try await git.operation(at: "/r") == .revert)
    }
}
