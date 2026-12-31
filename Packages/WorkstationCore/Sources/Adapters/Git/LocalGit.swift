import Foundation
import Application
import Domain

public struct LocalGit: LocalGitPort {
    private let runner: any CommandRunning
    private let discovery: GitRepositoryDiscovery?
    private let metadata: GitMetadataFiles
    private let workingFiles: GitWorkingFiles

    public init() {
        let locationOverrides: Set<String> = [
            "GIT_DIR", "GIT_WORK_TREE", "GIT_COMMON_DIR", "GIT_INDEX_FILE", "GIT_OBJECT_DIRECTORY",
            "GIT_ALTERNATE_OBJECT_DIRECTORIES", "GIT_NAMESPACE", "GIT_PREFIX",
        ]
        var environment = EnvironmentSanitizer.sanitize(ProcessInfo.processInfo.environment)
        environment["LC_ALL"] = "C"
        runner = ProcessRunner(environment: environment.filter { !locationOverrides.contains($0.key) })
        discovery = GitRepositoryDiscovery(filesystem: LocalGitDirectoryReader())
        metadata = GitMetadataFiles()
        workingFiles = GitWorkingFiles()
    }

    public init(runner: any CommandRunning, metadata: GitMetadataFiles = GitMetadataFiles(),
                workingFiles: GitWorkingFiles = GitWorkingFiles()) {
        self.workingFiles = workingFiles
        self.runner = runner
        self.metadata = metadata
        discovery = nil
    }

    public func initialize(at directory: String) async throws {
        _ = try await run(["init", "--", "."], at: directory)
    }

    public func clone(_ remote: String, into directory: String) async throws {
        let parent = URL(fileURLWithPath: directory).deletingLastPathComponent().path
        _ = try await run(["-c", "protocol.ext.allow=never", "clone", "--", remote, directory],
                          at: parent, timeout: 300)
    }

    public func discover(in directory: String) async throws -> [String] {
        do {
            return [try await root(at: directory)]
        } catch LocalGitError.missingRepository {
            guard let discovery else { return [] }
            let candidates = try discovery.candidates(in: directory)
            var roots: [String] = []
            for candidate in candidates {
                try Task.checkCancellation()
                do { roots.append(try await root(at: candidate)) }
                catch LocalGitError.missingRepository { continue }
            }
            return roots
        }
    }

    public func root(at directory: String) async throws -> String {
        let output = try await run(["rev-parse", "--show-toplevel"], at: directory)
        return output.hasSuffix("\n") ? String(output.dropLast()) : output
    }

    /// `--no-optional-locks`: o `status` comum grava o índice atualizado e, nessa hora, faria falhar um comando do agente.
    public func backgroundStatus(at directory: String) async throws -> GitStatus {
        try await status(at: directory, options: ["--no-optional-locks"])
    }

    public func status(at directory: String) async throws -> GitStatus {
        try await status(at: directory, options: [])
    }

    private func status(at directory: String, options: [String]) async throws -> GitStatus {
        let output = try await run(options + ["status", "--porcelain=v2", "-z", "--branch",
                                    "--untracked-files=all"], at: directory)
        var records = output.split(separator: "\0").makeIterator()
        var branch = ""
        var upstream: String?
        var ahead = 0
        var behind = 0
        var changes: [GitChange] = []
        while let record = records.next() {
            if record.hasPrefix("# branch.head ") {
                branch = String(record.dropFirst("# branch.head ".count))
                continue
            }
            if record.hasPrefix("# branch.upstream ") {
                upstream = String(record.dropFirst("# branch.upstream ".count))
            }
            if record.hasPrefix("# branch.ab ") {
                let fields = record.split(separator: " ")
                if fields.count == 4 {
                    ahead = Int(fields[2].dropFirst()) ?? 0
                    behind = Int(fields[3].dropFirst()) ?? 0
                }
            }
            switch record.first {
            case "?":
                changes.append(GitChange(path: String(record.dropFirst(2)), group: .pending, code: "?"))
            case "1", "2", "u":
                let kind = record.first
                let fieldCount = kind == "u" ? 10 : (kind == "2" ? 9 : 8)
                let fields = record.split(separator: " ", maxSplits: fieldCount,
                                          omittingEmptySubsequences: false)
                let original = kind == "2" ? records.next().map(String.init) : nil
                guard fields.count == fieldCount + 1, fields[1].count == 2 else { continue }
                let path = String(fields[fieldCount])
                if kind == "u" {
                    changes.append(GitChange(path: path, group: .conflict, code: "U"))
                    continue
                }
                for (group, code) in zip([GitChangeGroup.staged, .pending], fields[1]) where code != "." {
                    let source = code == "R" || code == "C" ? original : nil
                    changes.append(GitChange(path: path, originalPath: source, group: group, code: code))
                }
            default:
                break
            }
        }
        return GitStatus(branch: branch, changes: changes, upstream: upstream, ahead: ahead, behind: behind)
    }

    public func lineTotals(at directory: String) async throws -> [GitChange.ID: GitLineTotals] {
        async let staged = numstat(["--cached"], group: .staged, at: directory)
        async let pending = numstat([], group: .pending, at: directory)
        return try await staged.merging(pending) { first, _ in first }
    }

    private func numstat(_ options: [String], group: GitChangeGroup, at directory: String) async throws -> [GitChange.ID: GitLineTotals] {
        let output = try await run(["--no-optional-locks", "diff", "--numstat", "-z"] + options, at: directory)
        return Dictionary(uniqueKeysWithValues: Self.numstat(output).map { (GitChange(path: $0.key, group: group, code: "M").id, $0.value) })
    }

    /// Totais por caminho, na saída de `--numstat -z`.
    private static func numstat(_ output: String, includingBinaries: Bool = false) -> [String: GitLineTotals] {
        var records = output.split(separator: "\0", omittingEmptySubsequences: false).makeIterator()
        var totals: [String: GitLineTotals] = [:]
        while let record = records.next(), !record.isEmpty {
            let fields = record.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard fields.count == 3 else { continue }
            var path = fields[2]
            // Num renomeado, o caminho vem vazio e os dois nomes ocupam os registros seguintes.
            if path.isEmpty {
                guard records.next() != nil, let target = records.next() else { break }
                path = target
            }
            // Binários trazem "-" no lugar dos números.
            guard let added = Int(fields[0]), let removed = Int(fields[1]) else {
                if includingBinaries { totals[String(path)] = GitLineTotals(added: 0, removed: 0) }
                continue
            }
            totals[String(path)] = GitLineTotals(added: added, removed: removed)
        }
        return totals
    }

    public func head(at directory: String) async throws -> GitHead? {
        guard let output = try? await run(["log", "-1", "--format=%H%x00%B"], at: directory) else {
            try Task.checkCancellation()
            return nil
        }
        let fields = output.split(separator: "\0", maxSplits: 1)
        guard fields.count == 2 else { return nil }
        return GitHead(id: String(fields[0]), message: fields[1].trimmingCharacters(in: .newlines))
    }

    public func lastFetch(at directory: String) async -> Date? {
        metadata.gitDirectory(of: directory).flatMap { metadata.modified($0 + "/FETCH_HEAD") }
    }

    public func lineEnding(of path: String, at directory: String) async throws -> GitLineEnding? {
        let output = try await run(["ls-files", "--eol", "--cached", "--others", "--", path], at: directory)
        guard let field = output.split(whereSeparator: \.isWhitespace).first(where: { $0.hasPrefix("w/") }) else { return nil }
        return GitLineEnding(rawValue: String(field.dropFirst(2)))
    }

    public func diff(_ change: GitChange, ignoringWhitespace: Bool = false, at directory: String) async throws -> String {
        var arguments = ["diff", "--no-ext-diff", "--no-textconv", "--no-color"]
        if ignoringWhitespace { arguments.append("-w") }
        if change.group == .staged { arguments.append("--cached") }
        if change.code == "?" {
            arguments += ["--no-index", "--", "/dev/null", "./" + change.path]
            return try await run(arguments, at: directory, acceptsDifference: true)
        }
        return try await run(arguments + ["--"] + paths(for: change), at: directory)
    }

    public func applyHunk(_ index: Int, lines: Set<Int>, from patch: String, change: GitChange,
                          at directory: String) async throws {
        let staged = change.group == .staged
        try await apply(index, lines: lines, from: patch, change: change, reverse: staged, options: ["--cached"], at: directory)
    }

    public func revertHunk(_ index: Int, lines: Set<Int>, from patch: String, change: GitChange,
                           at directory: String) async throws {
        guard change.group == .pending else { throw LocalGitError.failed }
        try await apply(index, lines: lines, from: patch, change: change, reverse: true, options: [], at: directory)
    }

    private func apply(_ index: Int, lines: Set<Int>, from patch: String, change: GitChange, reverse: Bool,
                       options: [String], at directory: String) async throws {
        let parsed = GitDiff(patch)
        let selection = lines.isEmpty ? parsed.patch(forHunk: index)
            : parsed.patch(forHunk: index, selectedLines: lines, reversing: reverse)
        guard change.code == "M", change.group != .conflict, change.originalPath == nil,
              let selected = selection else { throw LocalGitError.failed }
        guard try await diff(change, at: directory) == patch else { throw LocalGitError.staleDiff }
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: temporary) }
        let file = temporary.appendingPathComponent("selection.patch")
        try Data(selected.utf8).write(to: file)
        var arguments = ["apply"] + options
        if !lines.isEmpty { arguments.append("--recount") }
        if reverse { arguments.append("--reverse") }
        _ = try await run(arguments + ["--", file.path], at: directory)
    }

    public func edit(_ change: GitChange, hunks: [Int: String], from patch: String, at directory: String) async throws {
        guard change.group == .pending, change.code != "D" else { throw LocalGitError.failed }
        let file = try workingFile(change.path, at: directory, unsupported: .unsupportedEdit)
        guard let text = try workingText(file, unsupported: .unsupportedEdit),
              let result = GitDiffEdit.apply(hunks, hunks: GitDiff(patch).hunks, to: text) else { throw LocalGitError.staleDiff }
        try workingFiles.write(Data(result.utf8), file)
    }

    public func updatePreparation(_ changes: [GitChange], group: GitChangeGroup,
                                  at directory: String) async throws {
        guard !changes.isEmpty, changes.allSatisfy({ $0.group == group }) else { return }
        let paths = Array(Set(changes.flatMap { paths(for: $0) })).sorted()
        if group != .staged {
            _ = try await run(["add", "--"] + paths, at: directory)
        } else {
            let head = try await runner.run("/usr/bin/git", ["rev-parse", "--verify", "HEAD"],
                                            workingDirectory: directory, timeout: 30)
            let command = head.exitCode == 0 ? ["reset", "--"] : ["rm", "--cached", "--"]
            _ = try await run(command + paths, at: directory)
        }
    }

    public func stashes(at directory: String) async throws -> [GitStash] {
        let output = try await run(["stash", "list", "-z", "--format=%gd%x00%H%x00%gs"], at: directory)
        let fields = output.split(separator: "\0", omittingEmptySubsequences: false)
        return stride(from: 0, to: max(0, fields.count - 2), by: 3).map { index in
            GitStash(id: String(fields[index]), commit: String(fields[index + 1]),
                     message: String(fields[index + 2]))
        }
    }

    public func stashDates(at directory: String) async throws -> [String: Date] {
        let output = try await run(["stash", "list", "-z", "--format=%H%x00%ct"], at: directory)
        let fields = output.split(separator: "\0", omittingEmptySubsequences: false)
        var dates: [String: Date] = [:]
        for index in stride(from: 0, to: max(0, fields.count - 1), by: 2) {
            dates[String(fields[index])] = TimeInterval(fields[index + 1]).map(Date.init(timeIntervalSince1970:))
        }
        return dates
    }

    public func stashDiff(_ stash: GitStash, at directory: String) async throws -> String {
        try await run(["stash", "show", "--patch", "--include-untracked", "--no-ext-diff", "--no-color",
                       "--", stash.commit], at: directory)
    }

    public func updateStash(_ action: GitStashAction, at directory: String) async throws {
        switch action {
        case .save(let message, let includeUntracked):
            let options = includeUntracked ? ["--include-untracked"] : []
            _ = try await run(["stash", "push"] + options + ["-m", message], at: directory)
        case .apply(let stash, let remove):
            _ = try await run(["stash", "apply", "--index", "--", stash.commit], at: directory)
            if remove { try await dropStash(stash, at: directory) }
        case .drop(let stash):
            try await dropStash(stash, at: directory)
        }
    }

    private func dropStash(_ stash: GitStash, at directory: String) async throws {
        let current = try await stashes(at: directory)
        guard current.contains(where: { $0.id == stash.id && $0.commit == stash.commit }) else {
            throw LocalGitError.staleStash
        }
        _ = try await run(["stash", "drop", "--", stash.id], at: directory)
    }

    public func worktrees(at directory: String) async throws -> [GitWorktree] {
        let output = try await run(["worktree", "list", "--porcelain", "-z"], at: directory)
        var worktrees: [GitWorktree] = []
        var path: String?
        var branch: String?
        for field in output.split(separator: "\0", omittingEmptySubsequences: false) {
            if field.hasPrefix("worktree ") { path = String(field.dropFirst("worktree ".count)) }
            if field.hasPrefix("branch refs/heads/") { branch = String(field.dropFirst("branch refs/heads/".count)) }
            if field.isEmpty, let current = path {
                worktrees.append(GitWorktree(path: current, branch: branch))
                path = nil
                branch = nil
            }
        }
        return worktrees
    }

    public func addWorktree(_ path: String, branch: String, at directory: String) async throws {
        _ = try await run(["worktree", "add", "-b", branch, "--", path], at: directory)
    }

    public func removeWorktree(_ path: String, at directory: String) async throws {
        _ = try await run(["worktree", "remove", "--", path], at: directory)
    }

    public func operation(at directory: String) async throws -> GitOperation? {
        let heads = [(GitOperation.rebase, "REBASE_HEAD"), (.merge, "MERGE_HEAD"), (.cherryPick, "CHERRY_PICK_HEAD"),
                     (.revert, "REVERT_HEAD")]
        if let folder = metadata.gitDirectory(of: directory) {
            return heads.first { metadata.exists(folder + "/" + $0.1) }?.0
        }
        for (operation, head) in heads {
            let result = try await runner.run("/usr/bin/git", ["rev-parse", "--verify", "--quiet", head],
                                              workingDirectory: directory, timeout: 30)
            try Task.checkCancellation()
            if result.exitCode == 0 { return operation }
        }
        return nil
    }

    public func finish(_ operation: GitOperation, abort: Bool, at directory: String) async throws {
        _ = try await run(["-c", "core.editor=true", operation.rawValue, abort ? "--abort" : "--continue"],
                          at: directory)
    }

    public func conflict(_ change: GitChange, at directory: String) async throws -> GitConflict {
        guard change.group == .conflict else { throw LocalGitError.failed }
        let file = try workingFile(change.path, at: directory)
        let working = try workingText(file)
        var versions: [String?] = []
        for stage in 1...3 {
            let result = try await runner.run("/usr/bin/git", ["show", ":\(stage):" + change.path],
                                              workingDirectory: directory, timeout: 30)
            try Task.checkCancellation()
            if result.exitCode == 0, result.stdout.contains(where: { $0 == "\0" || $0 == "�" }) {
                throw LocalGitError.unsupportedConflict
            }
            versions.append(result.exitCode == 0 ? result.stdout : nil)
        }
        return GitConflict(base: versions[0], current: versions[1], incoming: versions[2], working: working,
                           isEditedOutside: try await isEditedOutside(change.path, working: working, versions: versions, at: directory))
    }

    /// Refaz a mescla sem gravar nada e compara com o disco. Os nomes nos marcadores variam e ficam de fora.
    private func isEditedOutside(_ path: String, working: String?, versions: [String?], at directory: String) async throws -> Bool {
        guard let working, versions[1] != nil, versions[2] != nil else { return false }
        guard versions[0] != nil else { return !GitConflict.hasMarkers(working) }
        let merged = try await runner.run("/usr/bin/git", ["merge-file", "-p", "--object-id", ":2:" + path, ":1:" + path, ":3:" + path],
                                          workingDirectory: directory, timeout: 30)
        try Task.checkCancellation()
        // O código de saída é o número de conflitos; a partir de 128 é erro.
        guard merged.exitCode >= 0, merged.exitCode < 128 else { return !GitConflict.hasMarkers(working) }
        return Self.withoutMarkerNames(merged.stdout) != Self.withoutMarkerNames(working)
    }

    private static func withoutMarkerNames(_ text: String) -> [Substring] {
        text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { line in
            ["<<<<<<<", "|||||||", ">>>>>>>"].contains { line.hasPrefix($0) } ? line.prefix(7) : line
        }
    }

    public func resolve(_ change: GitChange, original: String?, with result: String?,
                        at directory: String) async throws {
        let snapshot = try await status(at: directory)
        guard snapshot.changes.contains(change), change.group == .conflict else { throw LocalGitError.staleDiff }
        let file = try workingFile(change.path, at: directory)
        guard try workingText(file) == original else { throw LocalGitError.staleDiff }
        guard let result else {
            _ = try await run(["rm", "--quiet", "--", change.path], at: directory)
            return
        }
        try workingFiles.write(Data(result.utf8), file)
        try await updatePreparation([change], group: .conflict, at: directory)
    }

    private func workingFile(_ path: String, at directory: String, unsupported: LocalGitError = .unsupportedConflict) throws -> URL {
        let root = URL(fileURLWithPath: directory).resolvingSymlinksInPath()
        let file = root.appendingPathComponent(path).standardizedFileURL
        guard file.path.hasPrefix(root.path + "/"), file.resolvingSymlinksInPath().path == file.path,
              (try? FileManager.default.destinationOfSymbolicLink(atPath: file.path)) == nil else {
            throw unsupported
        }
        return file
    }

    private func workingText(_ file: URL, unsupported: LocalGitError = .unsupportedConflict) throws -> String? {
        guard let data = try workingFiles.read(file) else { return nil }
        guard data.count <= 512_000, !data.contains(0), let text = String(data: data, encoding: .utf8) else {
            throw unsupported
        }
        return text
    }

    public func references(at directory: String) async throws -> [GitReference] {
        let output = try await run(["for-each-ref", "--sort=-creatordate", "--format=%(refname)%00%(creatordate:unix)%00%(symref)",
                                    "refs/heads", "refs/remotes", "refs/tags"], at: directory)
        let kinds: [(String, GitReference.Kind)] = [("refs/heads/", .branch), ("refs/remotes/", .remote), ("refs/tags/", .tag)]
        return output.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: "\0", omittingEmptySubsequences: false)
            // Atalhos como `origin/HEAD` só repetem outra referência.
            guard fields.count == 3, fields[2].isEmpty,
                  let (prefix, kind) = kinds.first(where: { fields[0].hasPrefix($0.0) }) else { return nil }
            return GitReference(name: String(fields[0].dropFirst(prefix.count)), kind: kind,
                                date: TimeInterval(fields[1]).map(Date.init(timeIntervalSince1970:)))
        }
    }

    public func updateReference(_ action: GitReferenceAction, at directory: String) async throws {
        let arguments: [String]
        switch action {
        case .createBranch(let name): arguments = ["branch", "--", name]
        case .createAndSwitch(let name):
            // O nome é o valor de `-c`: um hífen no começo seria lido como opção.
            guard !name.hasPrefix("-") else { throw LocalGitError.failed }
            arguments = ["switch", "-c", name]
        case .track(let reference): arguments = ["switch", "--track", reference.id]
        case .switchBranch(let name): arguments = ["switch", "--", name]
        case .renameBranch(let name, let target): arguments = ["branch", "-m", "--", name, target]
        case .deleteBranch(let name): arguments = ["branch", "-d", "--", name]
        case .createTag(let name): arguments = ["tag", "--no-sign", "--", name]
        case .checkoutTag(let name): arguments = ["switch", "--detach", "--", "refs/tags/" + name]
        case .merge(let reference): arguments = ["merge", "--no-edit", "--", reference.id]
        case .mergeCommit(let reference): arguments =
            // Sem `-m`, a mensagem traria o nome completo, `refs/heads/…`.
            ["merge", "--no-ff", "-m", "Merge branch '\(reference.name)'", "--", reference.id]
        case .rebase(let reference): arguments = ["rebase", "--", reference.id]
        case .cherryPick(let commit): arguments = ["cherry-pick"] + Self.mainline(commit) + ["--", commit.id]
        }
        _ = try await run(arguments, at: directory)
    }

    public func history(at directory: String) async throws -> [GitCommit] {
        try await history(options: ["--all", "--topo-order"], paths: [], at: directory)
    }

    public func log(allBranches: Bool, at directory: String) async throws -> [GitRevision] {
        // Sem `--all`: ele traria também os pontos de restauração que o app guarda em `refs/myworkstation`.
        let sources = allBranches ? ["--branches", "--remotes", "--tags"] : []
        let options = Self.revisionOptions
        let output: String
        do { output = try await run(["log"] + sources + ["HEAD"] + options, at: directory) }
        catch LocalGitError.failed {
            // Numa branch ainda sem commits, o HEAD não aponta para nada.
            let head = try await runner.run("/usr/bin/git", ["rev-parse", "--verify", "--quiet", "HEAD"], workingDirectory: directory, timeout: 30)
            guard head.exitCode != 0 else { throw LocalGitError.failed }
            guard allBranches else { return [] }
            output = try await run(["log"] + sources + options, at: directory)
        }
        return Self.revisions(output)
    }

    private static let revisionOptions = ["--topo-order", "-n", "100", "-z", "--decorate=full",
                                          "--format=%H%x00%P%x00%D%x00%an%x00%ct%x00%s", "--"]

    private static func revisions(_ output: String) -> [GitRevision] {
        let values = output.split(separator: "\0", omittingEmptySubsequences: false)
        return stride(from: 0, to: max(0, values.count - 5), by: 6).map { index in
            GitRevision(commit: GitCommit(id: String(values[index]), parents: values[index + 1].split(separator: " ").map(String.init),
                                          references: String(values[index + 2]), subject: String(values[index + 5])),
                        author: String(values[index + 3]), date: Date(timeIntervalSince1970: Double(values[index + 4]) ?? 0))
        }
    }

    public func commitsAhead(of base: String, at directory: String) async throws -> [String: Int] {
        let output = try await run(["for-each-ref", "--format=%(refname)%00%(ahead-behind:refs/heads/\(base))", "refs/heads"], at: directory)
        return output.split(separator: "\n").reduce(into: [:]) { counts, line in
            let fields = line.split(separator: "\0", maxSplits: 1)
            guard fields.count == 2, let ahead = fields[1].split(separator: " ").first.flatMap({ Int($0) }) else { return }
            counts[String(fields[0].dropFirst("refs/heads/".count))] = ahead
        }
    }

    public func mergePreview(source: String, into destination: String, at directory: String) async throws -> GitMergePreview {
        let from = "refs/heads/" + source, to = "refs/heads/" + destination
        async let count = run(["rev-list", "--count", to + ".." + from, "--"], at: directory)
        async let commits = run(["log", to + ".." + from] + Self.revisionOptions, at: directory)
        async let totals = run(["diff", "--numstat", "-z", "-M", "--end-of-options", to + "..." + from, "--"], at: directory)
        async let forecast = mergeForecast(from, into: to, at: directory)
        return try await GitMergePreview(commitCount: Int(count.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0,
                                         commits: Self.revisions(commits), totals: Self.numstat(totals, includingBinaries: true),
                                         forecast: forecast)
    }

    /// `merge-tree` faz o merge só no banco de objetos: a pasta e as branches ficam como estão.
    private func mergeForecast(_ source: String, into destination: String, at directory: String) async throws -> GitMergeForecast {
        let result = try await runner.run("/usr/bin/git", ["merge-tree", "--write-tree", "-z", "--name-only", "--no-messages", destination, source],
                                          workingDirectory: directory, timeout: 60)
        try Task.checkCancellation()
        switch result.exitCode {
        case 0: return .clean
        case 1: return .conflicts(result.stdout.split(separator: "\0").dropFirst().map(String.init))
        default: return .unknown
        }
    }

    public func commitDetails(_ commit: GitCommit, at directory: String) async throws -> GitCommitDetails {
        async let body = run(["show", "-s", "--format=%b", "--end-of-options", commit.id, "--"], at: directory)
        async let files = commitFiles(commit, at: directory)
        async let totals = run(Self.comparison(commit, "--numstat"), at: directory)
        return try await GitCommitDetails(body: body.trimmingCharacters(in: .whitespacesAndNewlines), files: files, totals: Self.numstat(totals))
    }

    /// Compara o commit com o primeiro pai; o primeiro commit do repositório não tem um.
    private static func comparison(_ commit: GitCommit, _ format: String) -> [String] {
        if let parent = commit.parents.first { return ["diff", format, "-z", "-M", "--end-of-options", parent, commit.id, "--"] }
        return ["diff-tree", "--root", "--no-commit-id", "-r", format, "-z", "-M", "--end-of-options", commit.id, "--"]
    }

    /// Num merge o Git exige escolher o pai; vale o primeiro, o mesmo da página do commit.
    private static func mainline(_ commit: GitCommit) -> [String] { commit.isMerge ? ["-m", "1"] : [] }

    public func revisions(of path: String, at directory: String) async throws -> [GitRevision] {
        let output = try await run(["log", "--follow", "-n", "100", "-z", "--name-status", "-M",
                                    "--format=%x01%H%x00%P%x00%an%x00%ct%x00%s", "--", path], at: directory)
        let fields = output.split(separator: "\0", omittingEmptySubsequences: false)
        var revisions: [GitRevision] = []
        var index = 0
        while index + 4 < fields.count {
            guard fields[index].first == "\u{1}" else { index += 1; continue }
            let commit = GitCommit(id: String(fields[index].dropFirst()), parents: fields[index + 1].split(separator: " ").map(String.init),
                                   references: "", subject: String(fields[index + 4]))
            let author = String(fields[index + 2])
            let date = Date(timeIntervalSince1970: Double(fields[index + 3]) ?? 0)
            index += 5
            // Merges não trazem arquivo. Nos demais, o estado vem depois de uma quebra de linha.
            var file: GitHistoryFile?
            if index + 1 < fields.count, fields[index].first == "\n" {
                let status = fields[index].dropFirst()
                let renamed = status.first == "R" || status.first == "C"
                if renamed, index + 2 < fields.count {
                    file = GitHistoryFile(path: String(fields[index + 2]), previousPath: String(fields[index + 1]), status: String(status))
                } else {
                    file = GitHistoryFile(path: String(fields[index + 1]), status: String(status))
                }
            }
            revisions.append(GitRevision(commit: commit, author: author, date: date, file: file))
        }
        return revisions
    }

    private func history(options: [String], paths: [String], at directory: String) async throws -> [GitCommit] {
        let output = try await run(["log"] + options + ["-n", "100", "-z",
                                   "--format=%H%x00%P%x00%D%x00%s", "--"] + paths, at: directory)
        let values = output.split(separator: "\0", omittingEmptySubsequences: false)
        return stride(from: 0, to: max(0, values.count - 3), by: 4).map { index in
            GitCommit(id: String(values[index]),
                      parents: values[index + 1].split(separator: " ").map(String.init),
                      references: String(values[index + 2]), subject: String(values[index + 3]))
        }
    }

    public func commitFiles(_ commit: GitCommit, at directory: String) async throws -> [GitHistoryFile] {
        let output = try await run(Self.comparison(commit, "--name-status"), at: directory)
        var fields = output.split(separator: "\0").makeIterator()
        var files: [GitHistoryFile] = []
        while let code = fields.next(), let path = fields.next() {
            let status = String(code)
            if code.hasPrefix("R") || code.hasPrefix("C") {
                guard let target = fields.next() else { break }
                files.append(GitHistoryFile(path: String(target), previousPath: String(path), status: status))
            } else {
                files.append(GitHistoryFile(path: String(path), status: status))
            }
        }
        return files
    }

    public func commitDiff(_ commit: GitCommit, file: GitHistoryFile? = nil,
                           at directory: String) async throws -> String {
        var paths: [String] = []
        if let file {
            if let previous = file.previousPath { paths.append(previous) }
            paths.append(file.path)
        }
        return try await run(["show", "--first-parent", "--diff-merges=first-parent", "--format=",
                              "--no-ext-diff", "--no-textconv", "--no-color",
                              "--end-of-options", commit.id, "--"] + paths, at: directory)
    }

    public func compare(_ reference: GitReference, at directory: String) async throws -> String {
        try await run(["diff", "--no-ext-diff", "--no-textconv", "--no-color", "--end-of-options",
                       reference.id, "HEAD", "--"], at: directory)
    }

    public func blame(_ change: GitChange, at directory: String) async throws -> GitBlame {
        if change.code == "?" || (change.group == .staged && change.code == "A") {
            return GitBlame(side: change.group == .staged ? .old : .new, lines: [])
        }
        // Preparado ou apagado: o lado que existe em commit é o antigo. Nos demais, vale o arquivo em disco.
        let old = change.group == .staged || change.code == "D"
        let path = old ? change.originalPath ?? change.path : change.path
        let output = try await run(["blame", "--line-porcelain"] + (old ? ["HEAD"] : []) + ["--", path], at: directory)
        return GitBlame(side: old ? .old : .new, lines: Self.blameLines(output))
    }

    static func blameLines(_ output: String) -> [GitBlameLine] {
        var lines: [GitBlameLine] = []
        var commit = "", author = "", summary = "", number = 0, date = Date.distantPast, startsEntry = true
        for part in output.utf8.split(separator: 10, omittingEmptySubsequences: false) {
            if part.first == 9 {
                let isLocal = commit.allSatisfy { $0 == "0" }
                lines.append(GitBlameLine(number: number, text: String(decoding: part.dropFirst(), as: UTF8.self),
                                          commit: isLocal ? nil : commit, author: isLocal ? "" : author, date: date,
                                          summary: isLocal ? "" : summary))
                startsEntry = true
                continue
            }
            let line = String(decoding: part, as: UTF8.self)
            if startsEntry {
                let fields = line.split(separator: " ")
                guard fields.count >= 3 else { continue }
                commit = String(fields[0])
                number = Int(fields[2]) ?? 0
                startsEntry = false
            } else if line.hasPrefix("author ") { author = String(line.dropFirst(7)) }
            else if line.hasPrefix("author-time ") { date = Date(timeIntervalSince1970: Double(line.dropFirst(12)) ?? 0) }
            else if line.hasPrefix("summary ") { summary = String(line.dropFirst(8)) }
        }
        return lines
    }

    public func remotes(at directory: String) async throws -> [String] {
        try await run(["remote"], at: directory).split(separator: "\n").map(String.init)
    }

    public func remoteRevision(remote: String, branch: String, at directory: String) async throws -> String {
        let reference = "refs/remotes/" + remote + "/" + branch
        let result = try await run(["rev-parse", "--verify", "--end-of-options", reference], at: directory)
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func updateRemote(_ action: GitRemoteAction, at directory: String) async throws {
        let arguments: [String]
        switch action {
        case .add(let name, let url):
            arguments = ["remote", "add", "--", name, url]
        case .setURL(let name, let url):
            arguments = ["remote", "set-url", "--", name, url]
        case .fetch(let remote): arguments = ["fetch", "--", remote]
        case .fetchDefault: arguments = ["fetch"]
        case .pull: arguments = ["pull", "--ff-only"]
        case .push: arguments = ["push"]
        case .publish(let remote, let branch):
            let ref = "refs/heads/" + branch
            arguments = ["push", "--set-upstream", "--", remote, ref + ":" + ref]
        case .forcePush(let remote, let branch, let expected):
            guard !expected.isEmpty, expected.allSatisfy(\.isHexDigit) else { throw LocalGitError.failed }
            let ref = "refs/heads/" + branch
            arguments = ["push", "--force-with-lease=" + ref + ":" + expected, "--", remote, ref + ":" + ref]
        }
        _ = try await run(arguments, at: directory, timeout: 300)
    }

    public func synchronize(at directory: String) async throws {
        _ = try await run(["pull", "--ff-only"], at: directory, timeout: 300)
        let current = try await status(at: directory)
        guard !current.changes.contains(where: { $0.group == .conflict }) else {
            throw LocalGitError.unresolvedConflicts
        }
        _ = try await run(["push"], at: directory, timeout: 300)
    }

    public func recover(_ action: GitRecovery, at directory: String) async throws {
        switch action {
        case .amend(let message):
            _ = try await run(["commit", "--amend", "-m", message], at: directory)
        case .amendKeepingMessage:
            _ = try await run(["commit", "--amend", "--no-edit"], at: directory)
        case .undoLocalCommit:
            let remotes = try await run(["for-each-ref", "--contains", "HEAD", "refs/remotes"], at: directory)
            guard remotes.isEmpty else { throw LocalGitError.publishedCommit }
            _ = try await run(["reset", "--soft", "HEAD^"], at: directory)
        case .revert(let commit):
            _ = try await run(["revert", "--no-edit"] + Self.mainline(commit) + ["--", commit.id], at: directory)
        case .discard(let change):
            guard change.group == .pending else { throw LocalGitError.failed }
            let arguments = change.code == "?" ? ["clean", "-f", "--"] : ["restore", "--worktree", "--"]
            _ = try await run(arguments + paths(for: change), at: directory)
        case .discardAll(let changes):
            guard changes.allSatisfy({ $0.group == .pending }) else { throw LocalGitError.failed }
            let tracked = changes.filter { $0.code != "?" }.flatMap { paths(for: $0) }
            let untracked = changes.filter { $0.code == "?" }.map(\.path)
            if !tracked.isEmpty { _ = try await run(["restore", "--worktree", "--"] + tracked, at: directory) }
            if !untracked.isEmpty { _ = try await run(["clean", "-f", "--"] + untracked, at: directory) }
        }
    }

    public func commit(_ message: String, at directory: String) async throws {
        _ = try await run(["commit", "-m", message], at: directory)
    }

    private func paths(for change: GitChange) -> [String] {
        change.originalPath.map { [$0, change.path] } ?? [change.path]
    }

    private func run(_ arguments: [String], at directory: String,
                     acceptsDifference: Bool = false, timeout: Double = 30) async throws -> String {
        let result: CommandResult
        do {
            result = try await runner.run("/usr/bin/git", ["--literal-pathspecs"] + arguments,
                                          workingDirectory: directory, timeout: timeout)
        } catch CommandError.notFound {
            throw LocalGitError.unavailable
        }
        try Task.checkCancellation()
        if result.exitCode == 0 || (acceptsDifference && result.exitCode == 1) { return result.stdout }
        if result.stderr.contains("not a git repository") { throw LocalGitError.missingRepository }
        if result.stderr.contains("Authentication failed") || result.stderr.contains("Permission denied (publickey)") {
            throw LocalGitError.authentication
        }
        if result.stderr.contains("Could not resolve host") || result.stderr.contains("Failed to connect") {
            throw LocalGitError.network
        }
        if result.stderr.contains("non-fast-forward") || result.stderr.contains("Not possible to fast-forward") ||
            result.stderr.contains("stale info") { throw LocalGitError.divergence }
        if result.stderr.contains("Author identity unknown") || result.stderr.contains("unable to auto-detect email") {
            throw LocalGitError.commitIdentity
        }
        if result.stderr.contains("failed to sign") { throw LocalGitError.commitSignature }
        if result.stderr.contains("would be overwritten") || result.stderr.contains("unstaged changes") ||
            result.stderr.contains("uncommitted changes") { throw LocalGitError.incompatibleChanges }
        if result.stderr.localizedCaseInsensitiveContains("permission denied") { throw LocalGitError.permissionDenied }
        throw LocalGitError.failed
    }
}

public enum LocalGitError: AppTextError {
    case unavailable, missingRepository, permissionDenied, unresolvedConflicts, staleDiff, incompatibleChanges, unsupportedConflict, unsupportedEdit, staleStash, publishedCommit, commitIdentity, commitSignature, authentication, network, divergence, failed

    public var text: AppText {
        switch self {
        case .unavailable: AppText("adapters.gitUnavailable", "Git indisponível.")
        case .missingRepository: AppText("adapters.theFolderDoesntContainAGit", "A pasta não contém um repositório Git.")
        case .permissionDenied: AppText("adapters.permissionToAccessTheRepositoryWas", "Permissão negada para acessar o repositório.")
        case .unresolvedConflicts: AppText("adapters.resolveTheConflictsBeforeSyncing", "Resolva os conflitos antes de sincronizar.")
        case .staleDiff: AppText("adapters.theContentChangedReviewTheUpdated", "O conteúdo mudou. Revise a comparação atualizada.")
        case .incompatibleChanges: AppText("adapters.thereAreLocalChangesIncompatibleWith", "Há alterações locais incompatíveis com esta operação.")
        case .unsupportedConflict: AppText("adapters.thisFileMustBeResolvedOutside", "Este arquivo exige resolução fora do editor de texto.")
        case .unsupportedEdit: AppText("adapters.thisFileCantBeEditedFrom", "Este arquivo não pode ser editado pelo diff.")
        case .staleStash: AppText("adapters.theStashListChangedReviewThe", "A lista de stashes mudou. Revise a seleção atualizada.")
        case .publishedCommit: AppText("adapters.aRemoteReferenceContainsThisCommit", "Uma referência remota contém este commit. Use Reverter no histórico.")
        case .commitIdentity: AppText("adapters.setYourNameAndEmailIn", "Configure nome e e-mail no Git para criar o commit.")
        case .commitSignature: AppText("adapters.gitCouldntSignTheCommit", "O Git não conseguiu assinar o commit.")
        case .authentication: AppText("adapters.theRemoteRejectedTheGitAuthentication", "O remoto rejeitou a autenticação do Git.")
        case .network: AppText("adapters.gitCouldntConnectToTheRemote", "O Git não conseguiu conectar ao remoto.")
        case .divergence: AppText("adapters.theRemoteReferenceDivergedFetchThe", "A referência remota divergiu. Busque as atualizações e revise o histórico.")
        case .failed: AppText("adapters.gitCouldntCompleteTheOperation", "O Git não conseguiu concluir a operação.")
        }
    }
}

// MARK: Git da sessão

extension LocalGit: SessionGitPort {
    public func currentBranch(at directory: String) async throws -> String? {
        let name = try await run(["rev-parse", "--abbrev-ref", "HEAD"], at: directory).trimmingCharacters(in: .newlines)
        return name.isEmpty || name == "HEAD" ? nil : name
    }

    public func defaultBranch(at directory: String) async throws -> String? {
        guard let name = try? await run(["symbolic-ref", "--quiet", "--short", "refs/remotes/origin/HEAD"], at: directory)
            .trimmingCharacters(in: .newlines), !name.isEmpty else { return nil }
        return name.hasPrefix("origin/") ? String(name.dropFirst("origin/".count)) : name
    }

    public func remoteURL(_ name: String, at directory: String) async throws -> String? {
        guard let url = try? await run(["remote", "get-url", "--", name], at: directory).trimmingCharacters(in: .newlines),
              !url.isEmpty else { return nil }
        return url
    }

    public func commitAll(_ message: String, at directory: String) async throws {
        _ = try await run(["add", "-A", "--", "."], at: directory, timeout: 120)
        try await commit(message, at: directory)
    }

    public func publish(remote: String, branch: String, at directory: String) async throws {
        try await updateRemote(.publish(remote: remote, branch: branch), at: directory)
    }
}
