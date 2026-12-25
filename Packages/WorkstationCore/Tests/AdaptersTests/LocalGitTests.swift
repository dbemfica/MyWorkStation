import Testing
@testable import Adapters

struct LocalGitTests {
    @Test func pendingEditOfStagedRenameUsesOnlyNewPath() async throws {
        let fixture = "2 RM N... 100644 100644 100644 abc def R100 new.swift\0old.swift\0"
        let runner = GitRunnerDouble(statusFixture: fixture)
        let git = LocalGit(runner: runner)
        let snapshot = try await git.status(at: "/synthetic/api")
        let pending = try #require(snapshot.changes.first { $0.group == .pending })
        #expect(pending.originalPath == nil)
        _ = try await git.diff(pending, at: "/synthetic/api")
        let commands = await runner.commands
        #expect(commands.last?.suffix(2) == ["--", "new.swift"])
    }

    @Test func porcelainV2DistinguishesRenameDeletionAndUnmergedEntries() async throws {
        let fixture = "# branch.head main\0" +
            "2 R. N... 100644 100644 100644 abc def R100 new name\0old\nname\0" +
            "1 .D N... 100644 100644 000000 abc def removed\0" +
            "u UU N... 100644 100644 100644 100644 abc def fed conflict\0"
        let git = LocalGit(runner: GitRunnerDouble(statusFixture: fixture))
        let status = try await git.status(at: "/synthetic/api")
        #expect(status.changes.map(\.group) == [.staged, .pending, .conflict])
        #expect(status.changes.map(\.code) == ["R", "D", "U"])
        #expect(status.changes.first?.path == "new name")
        #expect(status.changes.first?.originalPath == "old\nname")
    }

    @Test func commitFilesPreserveBothNamesForRenames() async throws {
        let git = LocalGit(runner: GitRunnerDouble())
        let commit = try #require(try await git.history(at: "/synthetic/api").first)
        let files = try await git.commitFiles(commit, at: "/synthetic/api")
        #expect(files.map(\.path) == ["new name.swift", "deleted.swift"])
        #expect(files.first?.previousPath == "old\nname.swift")
        #expect(files.last?.status == "D")
    }

    @Test func forcedPushRequiresAnExplicitLeaseAndDestination() async throws {
        let runner = GitRunnerDouble()
        let git = LocalGit(runner: runner)
        try await git.updateRemote(.forcePush(remote: "origin", branch: "feature/a", expected: "abc"),
                                   at: "/synthetic/api")
        let commands = await runner.commands
        #expect(commands.last == ["--literal-pathspecs", "push",
                                 "--force-with-lease=refs/heads/feature/a:abc", "--", "origin",
                                 "refs/heads/feature/a:refs/heads/feature/a"])
    }

    @Test func undoPreservesIndexAndRejectsKnownPublishedCommit() async throws {
        let localRunner = GitRunnerDouble()
        try await LocalGit(runner: localRunner).recover(.undoLocalCommit, at: "/synthetic/api")
        let localCommands = await localRunner.commands
        #expect(localCommands.last == ["--literal-pathspecs", "reset", "--soft", "HEAD^"])

        let publishedRunner = GitRunnerDouble(published: true)
        await #expect(throws: LocalGitError.self) {
            try await LocalGit(runner: publishedRunner).recover(.undoLocalCommit, at: "/synthetic/api")
        }
        let publishedCommands = await publishedRunner.commands
        #expect(!publishedCommands.contains { $0.contains("reset") })
    }

    @Test func stashUsesImmutableCommitForInspection() async throws {
        let runner = GitRunnerDouble()
        let git = LocalGit(runner: runner)
        let items = try await git.stashes(at: "/synthetic/api")
        let stash = try #require(items.first)
        #expect(stash.id == "stash@{0}")
        #expect(stash.commit == "aaa")
        _ = try await git.stashDiff(stash, at: "/synthetic/api")
        let commands = await runner.commands
        #expect(commands.last?.last == "aaa")
    }

    @Test func worktreeListPreservesPathsAndDetachedHead() async throws {
        let git = LocalGit(runner: GitRunnerDouble())
        let items = try await git.worktrees(at: "/synthetic/api")
        #expect(items.map(\.path) == ["/synthetic/api", "/synthetic/branch \ncopy"])
        #expect(items.map(\.branch) == ["main", nil])
    }

    @Test func mergeContinuationAndAbortUseDetectedOperation() async throws {
        let runner = GitRunnerDouble()
        let git = LocalGit(runner: runner)
        let operation = try #require(try await git.operation(at: "/synthetic/api"))
        #expect(operation == .merge)
        try await git.finish(operation, abort: false, at: "/synthetic/api")
        try await git.finish(operation, abort: true, at: "/synthetic/api")
        let commands = await runner.commands
        #expect(commands.suffix(2) == [
            ["--literal-pathspecs", "-c", "core.editor=true", "merge", "--continue"],
            ["--literal-pathspecs", "-c", "core.editor=true", "merge", "--abort"],
        ])
    }

    @Test func branchAndTagSwitchUseTheirOwnGitCommands() async throws {
        let runner = GitRunnerDouble()
        let git = LocalGit(runner: runner)
        try await git.updateReference(.switchBranch("feature/a"), at: "/synthetic/api")
        try await git.updateReference(.checkoutTag("v1"), at: "/synthetic/api")
        try await git.updateReference(.deleteBranch("old"), at: "/synthetic/api")
        let commands = await runner.commands
        #expect(commands == [
            ["--literal-pathspecs", "switch", "--", "feature/a"],
            ["--literal-pathspecs", "switch", "--detach", "--", "refs/tags/v1"],
            ["--literal-pathspecs", "branch", "-d", "--", "old"],
        ])
    }

    @Test func historyKeepsParentsAndReadsACommitWithoutCheckout() async throws {
        let runner = GitRunnerDouble()
        let git = LocalGit(runner: runner)
        let history = try await git.history(at: "/synthetic/api")
        let commit = try #require(history.first)
        #expect(commit.parents == ["aaa", "bbb"])
        #expect(commit.subject == "Synthetic merge")
        #expect(try await git.commitDiff(commit, at: "/synthetic/api") == "synthetic patch")
        let commands = await runner.commands
        #expect(commands.count == 2)
        #expect(commands.last?.contains("show") == true)
    }

    @Test func synchronizationStopsAfterFailedPull() async throws {
        let runner = GitRunnerDouble(failingCommand: "pull")
        let git = LocalGit(runner: runner)
        await #expect(throws: LocalGitError.self) {
            try await git.synchronize(at: "/synthetic/api")
        }
        let commands = await runner.commands
        #expect(commands == [["--literal-pathspecs", "pull", "--ff-only"]])
    }

    @Test func initializationAndCloneUseExplicitPaths() async throws {
        let runner = GitRunnerDouble()
        let git = LocalGit(runner: runner)
        try await git.initialize(at: "/synthetic/workspace")
        try await git.clone("https://example.invalid/project.git", into: "/synthetic/workspace/repo")
        let commands = await runner.commands
        #expect(commands == [
            ["--literal-pathspecs", "init", "--", "."],
            ["--literal-pathspecs", "-c", "protocol.ext.allow=never", "clone", "--", "https://example.invalid/project.git",
             "/synthetic/workspace/repo"],
        ])
    }

    @Test func indexAndDiskRemainSeparateForTheSamePath() async throws {
        let runner = GitRunnerDouble()
        let git = LocalGit(runner: runner)
        let snapshot = try await git.status(at: "/synthetic/api")
        #expect(snapshot.branch == "main")
        #expect(snapshot.changes.map(\.path) == ["file \nname.swift", "file \nname.swift"])
        #expect(snapshot.changes.map(\.group) == [.staged, .pending])
        #expect(snapshot.changedPathCount == 1)
        let staged = try await git.diff(snapshot.changes[0], at: "/synthetic/api")
        let pending = try await git.diff(snapshot.changes[1], at: "/synthetic/api")
        #expect(staged == "+A")
        #expect(pending == "+B")
        try await git.commit("A", at: "/synthetic/api")
        let commands = await runner.commands
        #expect(commands.last == ["--literal-pathspecs", "commit", "-m", "A"])
        let after = try await git.status(at: "/synthetic/api")
        #expect(after.changes.map(\.group) == [.pending])
        let remaining = try #require(after.changes.first)
        #expect(try await git.diff(remaining, at: "/synthetic/api") == "+B")
    }
}

private actor GitRunnerDouble: CommandRunning {
    var commands: [[String]] = []
    let failingCommand: String?
    let published: Bool
    let statusFixture: String?
    private var committed = false

    init(failingCommand: String? = nil, published: Bool = false, statusFixture: String? = nil) {
        self.failingCommand = failingCommand
        self.published = published
        self.statusFixture = statusFixture
    }

    func run(_ executable: String, _ arguments: [String], workingDirectory: String?,
             timeout: Double) async throws -> CommandResult {
        commands.append(arguments)
        if let failingCommand, arguments.contains(failingCommand) {
            return CommandResult(exitCode: 1, stdout: "", stderr: "synthetic failure")
        }
        let output: String
        if arguments.contains("commit") {
            committed = true
            output = ""
        } else if arguments.contains("rev-parse") {
            return CommandResult(exitCode: arguments.contains("MERGE_HEAD") ? 0 : 1, stdout: "", stderr: "")
        } else if arguments.contains("for-each-ref"), arguments.contains("--contains") {
            output = published ? "refs/remotes/origin/main\n" : ""
        } else if arguments.contains("stash") {
            output = arguments.contains("list") ? "stash@{0}\0aaa\0Synthetic stash\0" : "stash patch"
        } else if arguments.contains("worktree") {
            output = "worktree /synthetic/api\0HEAD aaa\0branch refs/heads/main\0\0" +
                "worktree /synthetic/branch \ncopy\0HEAD bbb\0detached\0\0"
        } else if arguments.contains("status") {
            let state = committed ? ".M" : "MM"
            output = statusFixture ?? ("# branch.oid abc\0# branch.head main\0" +
                "1 \(state) N... 100644 100644 100644 abc def file \nname.swift\0")
        } else if arguments.contains("log") {
            output = "ccc\0aaa bbb\0HEAD -> main\0Synthetic merge\0"
        } else if arguments.contains("show") {
            output = "synthetic patch"
        } else if arguments.contains("--name-status") {
            output = "R100\0old\nname.swift\0new name.swift\0D\0deleted.swift\0"
        } else if arguments.contains("diff") {
            output = arguments.contains("--cached") ? "+A" : "+B"
        } else {
            output = ""
        }
        return CommandResult(exitCode: 0, stdout: output, stderr: "")
    }
}
