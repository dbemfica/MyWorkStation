import Foundation
import Testing
import Domain
import Application
@testable import Adapters

/// Executor de Git simulado: devolve respostas por comando e registra argumentos e ambiente. Nenhum repositório real.
actor ScriptedGitRunner: CommandRunning {
    struct Call: Sendable {
        var arguments: [String]
        var environment: [String: String]
        var directory: String?
    }
    private(set) var calls: [Call] = []
    private let responses: [(match: [String], result: CommandResult)]

    init(_ responses: [(match: [String], result: CommandResult)]) { self.responses = responses }

    static func ok(_ stdout: String = "") -> CommandResult { CommandResult(exitCode: 0, stdout: stdout, stderr: "") }
    static func fail(_ code: Int32 = 1, _ stderr: String = "") -> CommandResult { CommandResult(exitCode: code, stdout: "", stderr: stderr) }

    func run(_ executable: String, _ arguments: [String], workingDirectory: String?, timeout: Double) async throws -> CommandResult {
        try await run(executable, arguments, workingDirectory: workingDirectory, timeout: timeout, environment: [:])
    }

    func run(_ executable: String, _ arguments: [String], workingDirectory: String?, timeout: Double,
             environment: [String: String]) async throws -> CommandResult {
        calls.append(Call(arguments: arguments, environment: environment, directory: workingDirectory))
        let args = arguments.filter { $0 != "--literal-pathspecs" }
        for (match, result) in responses where args.starts(with: match) { return result }
        return Self.ok()
    }

    func commands() -> [[String]] { calls.map { $0.arguments.filter { $0 != "--literal-pathspecs" } } }
}

final class RemovedFiles: @unchecked Sendable {
    private let lock = NSLock()
    private var _paths: [String] = []
    var paths: [String] { lock.withLock { _paths } }
    func add(_ p: String) { lock.withLock { _paths.append(p) } }
}

@Suite("Adaptadores: pontos de restauração, Git da sessão, anexos e texto auxiliar")
struct RuntimeWorkspaceTests {
    static let repo: [(match: [String], result: CommandResult)] = [
        (["rev-parse", "--show-toplevel"], ScriptedGitRunner.ok("/sintetico/repo\n")),
        (["rev-parse", "--absolute-git-dir"], ScriptedGitRunner.ok("/sintetico/repo/.git\n")),
        (["rev-parse", "--verify", "-q", "HEAD^{commit}"], ScriptedGitRunner.ok("headsha\n")),
        (["write-tree"], ScriptedGitRunner.ok("treesha\n")),
        (["commit-tree"], ScriptedGitRunner.ok("snapsha\n")),
    ]

    // MARK: Pontos de restauração

    @Test func checkpointWritesTheTreeWithATemporaryIndexAndKeepsItInAPrivateRef() async throws {
        let runner = ScriptedGitRunner(Self.repo)
        let removed = RemovedFiles()
        let git = GitCheckpoints(runner: runner, removeFile: { removed.add($0) })
        let commit = try await git.checkpoint(at: "/sintetico/repo/sub", ref: "refs/myworkstation/checkpoints/s/m-antes")
        #expect(commit == "snapsha")
        let calls = await runner.calls
        let commands = await runner.commands()
        #expect(commands.contains(["read-tree", "HEAD"]))
        #expect(commands.contains(["add", "-A", "--", "."]))
        #expect(commands.contains(["commit-tree", "treesha", "-p", "headsha", "-m", "My Workstation: ponto de restauração"]))
        #expect(commands.last == ["update-ref", "refs/myworkstation/checkpoints/s/m-antes", "snapsha"])
        // Índice temporário dentro do .git: o índice do usuário não muda.
        let add = try #require(calls.first { $0.arguments.contains("add") })
        let index = try #require(add.environment["GIT_INDEX_FILE"])
        #expect(index.hasPrefix("/sintetico/repo/.git/myworkstation-") && index.hasSuffix(".index"))
        let commitTree = try #require(calls.first { $0.arguments.contains("commit-tree") })
        #expect(commitTree.environment["GIT_AUTHOR_NAME"] == "My Workstation")
        #expect(commitTree.environment["GIT_COMMITTER_EMAIL"] != nil)
        #expect(removed.paths == [index])
        // Nada de checkout, reset, stash ou commit na branch.
        #expect(!commands.contains { ["checkout", "reset", "stash", "commit"].contains($0.first ?? "") })
        #expect(calls.allSatisfy { $0.directory == "/sintetico/repo" || $0.arguments.contains("--show-toplevel") })
    }

    @Test func checkpointOutsideGitReturnsNil() async throws {
        let runner = ScriptedGitRunner([(["rev-parse", "--show-toplevel"], ScriptedGitRunner.fail(128, "fatal: not a git repository"))])
        let git = GitCheckpoints(runner: runner, removeFile: { _ in })
        #expect(try await git.checkpoint(at: "/tmp/solto", ref: "refs/x") == nil)
        #expect(await runner.commands().count == 1)
    }

    @Test func checkpointInARepositoryWithoutCommitsHasNoParent() async throws {
        var responses = Self.repo
        responses.insert((["rev-parse", "--verify", "-q", "HEAD^{commit}"], ScriptedGitRunner.fail(1)), at: 0)
        let runner = ScriptedGitRunner(responses)
        let git = GitCheckpoints(runner: runner, removeFile: { _ in })
        _ = try await git.checkpoint(at: "/sintetico/repo", ref: "refs/x")
        let commands = await runner.commands()
        #expect(!commands.contains(["read-tree", "HEAD"]))
        #expect(commands.contains(["commit-tree", "treesha", "-m", "My Workstation: ponto de restauração"]))
    }

    @Test func diffComparesTwoPointsOrThePointWithTheCurrentState() async throws {
        let runner = ScriptedGitRunner(Self.repo + [(["diff"], ScriptedGitRunner.ok("diff --git a/x b/x\n"))])
        let git = GitCheckpoints(runner: runner, removeFile: { _ in })
        #expect(try await git.diff(from: "a1", to: "b2", at: "/sintetico/repo") == "diff --git a/x b/x\n")
        #expect(await runner.commands().last == ["diff", "--no-color", "--no-ext-diff", "-M", "a1", "b2", "--"])
        _ = try await git.diff(from: "a1", to: nil, at: "/sintetico/repo")
        #expect(await runner.commands().last == ["diff", "--no-color", "--no-ext-diff", "-M", "a1", "snapsha", "--"])
        _ = try await git.uncommittedDiff(at: "/sintetico/repo")
        #expect(await runner.commands().last == ["diff", "--no-color", "--no-ext-diff", "-M", "headsha", "snapsha", "--"])
    }

    @Test func restoreKeepsABackupDeletesNewFilesAndRestoresTheRest() async throws {
        let status = "A\u{0}novo.txt\u{0}M\u{0}App/main.swift\u{0}D\u{0}apagado.md\u{0}A\u{0}../fora.txt\u{0}"
        let runner = ScriptedGitRunner(Self.repo + [(["diff", "--name-status"], ScriptedGitRunner.ok(status))])
        let removed = RemovedFiles()
        let git = GitCheckpoints(runner: runner, removeFile: { removed.add($0) })
        try await git.restore("antes1", at: "/sintetico/repo", backupRef: "refs/myworkstation/backups/s/1")
        let commands = await runner.commands()
        #expect(commands.contains(["update-ref", "refs/myworkstation/backups/s/1", "snapsha"]))
        #expect(commands.contains(["diff", "--name-status", "-z", "--no-renames", "antes1", "snapsha", "--"]))
        #expect(commands.last == ["restore", "--source=antes1", "--worktree", "--", "App/main.swift", "apagado.md"])
        // Arquivos criados depois do ponto saem; caminhos fora do repositório são ignorados.
        #expect(removed.paths.contains("/sintetico/repo/novo.txt"))
        #expect(!removed.paths.contains { $0.contains("fora.txt") })
    }

    // MARK: Git da sessão

    @Test func sessionGitCommandsUseSeparateArguments() async throws {
        let runner = ScriptedGitRunner([
            (["rev-parse", "--abbrev-ref", "HEAD"], ScriptedGitRunner.ok("sessao/a\n")),
            (["symbolic-ref", "--quiet", "--short", "refs/remotes/origin/HEAD"], ScriptedGitRunner.ok("origin/main\n")),
            (["remote", "get-url", "--", "origin"], ScriptedGitRunner.ok("git@github.com:acme/api.git\n")),
        ])
        let git = LocalGit(runner: runner)
        #expect(try await git.currentBranch(at: "/r") == "sessao/a")
        #expect(try await git.defaultBranch(at: "/r") == "main")
        #expect(try await git.remoteURL("origin", at: "/r") == "git@github.com:acme/api.git")
        try await git.commitAll("Mensagem; rm -rf /", at: "/r")
        try await git.publish(remote: "origin", branch: "sessao/a", at: "/r")
        let commands = await runner.commands()
        #expect(commands.contains(["add", "-A", "--", "."]))
        #expect(commands.contains(["commit", "-m", "Mensagem; rm -rf /"]))
        #expect(commands.last == ["push", "--set-upstream", "--", "origin", "refs/heads/sessao/a:refs/heads/sessao/a"])
    }

    @Test func detachedHeadHasNoBranchAndMissingDefaultIsNil() async throws {
        let runner = ScriptedGitRunner([
            (["rev-parse", "--abbrev-ref", "HEAD"], ScriptedGitRunner.ok("HEAD\n")),
            (["symbolic-ref"], ScriptedGitRunner.fail(1)),
            (["remote", "get-url"], ScriptedGitRunner.fail(2, "error: No such remote")),
        ])
        let git = LocalGit(runner: runner)
        #expect(try await git.currentBranch(at: "/r") == nil)
        #expect(try await git.defaultBranch(at: "/r") == nil)
        #expect(try await git.remoteURL("origin", at: "/r") == nil)
    }

    @Test func remotesAreRecognized() {
        #expect(RemoteRepository.parse("git@github.com:acme/api.git") == RemoteRepository(kind: .github, scope: "acme/api"))
        #expect(RemoteRepository.parse("https://github.com/acme/api") == RemoteRepository(kind: .github, scope: "acme/api"))
        #expect(RemoteRepository.parse("https://org@dev.azure.com/org/Projeto/_git/repo") == RemoteRepository(kind: .azureDevOps, scope: "Projeto/repo"))
        #expect(RemoteRepository.parse("git@ssh.dev.azure.com:v3/org/Projeto/repo") == RemoteRepository(kind: .azureDevOps, scope: "Projeto/repo"))
        #expect(RemoteRepository.parse("https://org.visualstudio.com/Projeto/_git/repo") == RemoteRepository(kind: .azureDevOps, scope: "Projeto/repo"))
        #expect(RemoteRepository.parse("https://gitlab.com/acme/api.git") == nil)
    }

    // MARK: Anexos

    func request(_ attachments: [Domain.Attachment], text: String = "Veja") -> AgentTurnRequest {
        var r = ClaudeCodeConnectorTests.request()
        r.text = text
        r.attachments = attachments
        return r
    }

    @Test func codexSendsImagesAsLocalImagesAndPastedTextInline() {
        let r = request([.image(path: "/tmp/print.png", name: "print.png", mediaType: "image/png", byteCount: 10), .pastedText("log\nlinha")])
        let input = CodexConnector.input(for: r)
        #expect(input.first?["text"]?.string?.contains("```\nlog\nlinha\n```") == true)
        #expect(input.contains { $0["type"]?.string == "localImage" && $0["path"]?.string == "/tmp/print.png" })
    }

    @Test func claudeSendsImagesAsBase64Blocks() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ws-anexo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("sintetica.png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: file)
        let r = request([.image(path: file.path, name: "sintetica.png", mediaType: "image/png", byteCount: 4), .pastedText("colado")])
        let content = try #require(ClaudeCodeConnector.userMessage(for: r)["message"]?["content"]?.array)
        #expect(content.first?["text"]?.string?.contains("colado") == true)
        let image = try #require(content.first { $0["type"]?.string == "image" })
        #expect(image["source"]?["type"]?.string == "base64")
        #expect(image["source"]?["media_type"]?.string == "image/png")
        #expect(image["source"]?["data"]?.string == Data([0x89, 0x50, 0x4E, 0x47]).base64EncodedString())
    }

    @Test func claudeSkipsUnreadableImagesWithANote() throws {
        let r = request([.image(path: "/nao/existe.png", name: "existe.png", mediaType: "image/png", byteCount: 4)])
        let content = try #require(ClaudeCodeConnector.userMessage(for: r)["message"]?["content"]?.array)
        #expect(!content.contains { $0["type"]?.string == "image" })
        #expect(content.first?["text"]?.string?.contains("não foi possível ler a imagem existe.png") == true)
    }

    @Test func runtimesDeclareImagesAndTextGeneration() {
        let claude = ClaudeCodeConnectorTests.Harness().connector.runtimeCapabilities
        let codex = CodexConnectorTests.Harness().connector.runtimeCapabilities
        #expect(claude.imageAttachments && claude.textGeneration)
        #expect(codex.imageAttachments && codex.textGeneration)
    }

    // MARK: Texto auxiliar

    @Test func claudeGeneratesTextInAOneShotProcessWithoutTools() async throws {
        let h = ClaudeCodeConnectorTests.Harness(script: { message, t in
            guard message["type"]?.string == "user" else { return }
            t.emit(["type": "system", "subtype": "init", "session_id": "gen"])
            t.emit(["type": "result", "subtype": "success", "is_error": false, "result": "Ajusta o login", "session_id": "gen"])
        })
        let text = try await h.connector.generateText(TextGenerationRequest(
            prompt: "Escreva a mensagem", selection: AgentSelection(providerID: ConnectorID("claude-code"), modelID: "haiku"),
            workingDirectory: "/tmp/projeto"))
        #expect(text == "Ajusta o login")
        let spawn = try #require(h.spawns.first)
        let args = spawn.args
        #expect(args[try #require(args.firstIndex(of: "--tools")) + 1] == "")
        #expect(args.contains("--no-session-persistence"))
        #expect(args[try #require(args.firstIndex(of: "--model")) + 1] == "haiku")
        #expect(!args.contains("--resume") && !args.contains("--session-id"))
        let sent = spawn.transport.sent.first { $0["type"]?.string == "user" }
        #expect(sent?["message"]?["content"]?.array?.first?["text"]?.string == "Escreva a mensagem")
    }

    @Test func claudeGenerationErrorIsReported() async {
        let h = ClaudeCodeConnectorTests.Harness(script: { message, t in
            guard message["type"]?.string == "user" else { return }
            t.emit(["type": "result", "subtype": "error_during_execution", "is_error": true, "result": "limite", "session_id": "gen"])
        })
        await #expect(throws: NormalizedError.self) {
            _ = try await h.connector.generateText(TextGenerationRequest(
                prompt: "x", selection: AgentSelection(providerID: ConnectorID("claude-code"), modelID: "haiku"), workingDirectory: nil))
        }
    }

    @Test func codexGeneratesTextInAnEphemeralReadOnlyThread() async throws {
        let h = CodexConnectorTests.Harness()
        h.transport.on("thread/start", result: ["thread": ["id": "G1"], "model": "gpt-5.5"])
        h.transport.on("turn/start", result: ["turn": ["id": "GT", "status": "inProgress", "items": []]])
        let task = Task {
            try await h.connector.generateText(TextGenerationRequest(
                prompt: "Título?", selection: AgentSelection(providerID: ConnectorID("codex"), modelID: "gpt-5.5"), workingDirectory: "/tmp/p"))
        }
        await h.transport.waitFor("turn/start")
        h.transport.notify("item/completed", ["threadId": "G1", "turnId": "GT", "item": ["type": "agentMessage", "id": "I1", "text": "Revisão do login"]])
        h.transport.notify("turn/completed", ["threadId": "G1", "turn": ["id": "GT", "status": "completed", "items": []]])
        #expect(try await task.value == "Revisão do login")
        let thread = try #require(h.transport.sent("thread/start").first?["params"])
        #expect(thread["ephemeral"]?.bool == true)
        #expect(thread["sandbox"]?.string == "read-only")
        #expect(thread["approvalPolicy"]?.string == "never")
        let turn = try #require(h.transport.sent("turn/start").first?["params"])
        #expect(turn["input"]?.array?.first?["text"]?.string == "Título?")
    }
}
