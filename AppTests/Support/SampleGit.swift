import Foundation
import os
import Domain
import Adapters

/// Repositório fictício em memória, equivalente ao do `git.html`. Responde aos comandos do `LocalGit` e guarda
/// o que foi pedido; nenhum repositório real é lido.
final class SampleGit: CommandRunning, Sendable {
    static let root = "/Exemplo/MyWorkStation"
    static let otherRoot = "/Exemplo/WorkstationCore"

    struct File: Equatable {
        var path: String
        /// Letras do índice e do disco, como no `status`; "UU" é conflito e "??" não rastreado.
        var state: String
        var staged = (0, 0)
        var pending = (0, 0)
        var original: String?
        static func == (a: File, b: File) -> Bool { a.path == b.path && a.state == b.state }
    }

    struct State {
        var files: [File] = []
        var branch = "feat/git-source-control"
        var upstream: String? = "origin/feat/git-source-control"
        var ahead = 3
        var behind = 1
        var remotes = ["origin"]
        var stashes = [("aaa1", "WIP: grafo de commits", 3 * 3600), ("aaa2", "Teste de layout do diff lado a lado", 26 * 3600)]
        var message = "feat(git): adiciona painel de controle de código-fonte"
        var commands: [[String]] = []
        /// Primeira palavra do comando → texto de erro.
        var failures: [String: String] = [:]
        var isMerging = true
        /// Arquivos em conflito gravados pelo app ou editados fora dele.
        var working: [String: String] = [:]
        /// Caminhos que a versão recebida excluiu.
        var deletedByIncoming: Set<String> = []
        /// Pastas do repositório, a principal primeiro. A da raiz usa `branch`.
        var worktrees: [(path: String, branch: String)] = []
        /// Alterações sem commit nas outras worktrees.
        var worktreeFiles: [String: [File]] = [:]
        /// Commits de cada branch que faltam na main.
        var commitsAhead: [String: Int] = [:]
        /// O merge para em conflito neste arquivo.
        var mergeConflict: String?
    }

    let state: OSAllocatedUnfairLock<State>

    /// Porta pronta para o app, com os arquivos de controle do Git também simulados.
    var port: LocalGit {
        let folder = Self.root + "/.git"
        return LocalGit(runner: self, metadata: GitMetadataFiles(
            exists: { [state] path in
                path == folder || path == folder + "/HEAD" || (path == folder + "/MERGE_HEAD" && state.withLock { $0.isMerging })
            },
            read: { _ in nil }, modified: { _ in .now.addingTimeInterval(-120) }), workingFiles: GitWorkingFiles(
            read: { [state] file in state.withLock { Data(($0.working[Self.path(file)] ?? ($0.isMerging ? Self.conflictWorking : Self.diffWorking)).utf8) } },
            write: { [state] data, file in state.withLock { $0.working[Self.path(file)] = String(decoding: data, as: UTF8.self) } }))
    }

    private static func path(_ file: URL) -> String { String(file.path.dropFirst(root.count + 1)) }

    static let files = [
        File(path: "App/Features/Git/GitView.swift", state: "UU"),
        File(path: "Packages/WorkstationCore/Sources/Domain/GitStatus.swift", state: "M.", staged: (8, 2)),
        File(path: "design-system/tokens.json", state: "M.", staged: (2, 0)),
        File(path: "App/Features/Git/GitController.swift", state: ".M", pending: (12, 3)),
        File(path: "App/Features/Git/GitDiffView.swift", state: ".M", pending: (6, 1)),
        File(path: "App/Features/Git/GitGraphView.swift", state: "??"),
        File(path: "App/Features/Git/LegacyGitSheet.swift", state: ".D", pending: (0, 6)),
        File(path: "App/Features/Rail/RailView.swift", state: ".R", pending: (1, 1), original: "App/Features/Rail/Rail.swift"),
    ]

    init(files: [File] = SampleGit.files, _ change: (inout State) -> Void = { _ in }) {
        var initial = State()
        initial.files = files
        initial.isMerging = files.contains { $0.state == "UU" }
        change(&initial)
        state = OSAllocatedUnfairLock(uncheckedState: initial)
    }

    /// Comandos que mudam algo, sem as opções gerais.
    var actions: [[String]] {
        let reads: Set<String> = ["status", "rev-parse", "diff", "log", "stash list", "for-each-ref", "ls-files", "remote", "show", "blame", "merge-file", "diff-tree",
                                  "rev-list", "merge-tree", "symbolic-ref", "worktree list"]
        return commands.filter { command in
            !reads.contains(command[0]) && !reads.contains(command.prefix(2).joined(separator: " "))
        }
    }

    var commands: [[String]] { state.withLock { $0.commands } }
    func update(_ change: @Sendable (inout State) -> Void) { state.withLock { change(&$0) } }

    func run(_ executable: String, _ arguments: [String], workingDirectory: String?, timeout: Double) async throws -> CommandResult {
        let command = arguments.filter { $0 != "--literal-pathspecs" && $0 != "--no-optional-locks" }
        return state.withLock { state in
            state.commands.append(command)
            if let failure = state.failures[command[0]] { return CommandResult(exitCode: 1, stdout: "", stderr: failure) }
            if command.contains("--verify") {
                let merging = state.isMerging && command.contains("MERGE_HEAD") && workingDirectory == Self.root
                return CommandResult(exitCode: merging || (command.contains("HEAD") && workingDirectory == Self.root) ? 0 : 1, stdout: "", stderr: "")
            }
            if command[0] == "merge-tree" {
                return CommandResult(exitCode: state.mergeConflict == nil ? 0 : 1, stdout: "0a1b\u{0}" + (state.mergeConflict.map { $0 + "\u{0}" } ?? ""), stderr: "")
            }
            if command[0] == "merge", let path = state.mergeConflict {
                state.files = [File(path: path, state: "UU")]
                state.isMerging = true
                return CommandResult(exitCode: 1, stdout: "", stderr: "")
            }
            if command[0] == "merge-file" { return CommandResult(exitCode: 2, stdout: Self.conflictWorking, stderr: "") }
            if command[0] == "show", let stage = command.last, stage.hasPrefix(":") {
                if stage.hasPrefix(":3:"), state.deletedByIncoming.contains(String(stage.dropFirst(3))) {
                    return CommandResult(exitCode: 128, stdout: "", stderr: "")
                }
                let text = stage.hasPrefix(":1:") ? Self.conflictBase : stage.hasPrefix(":2:") ? Self.conflictCurrent : Self.conflictIncoming
                return CommandResult(exitCode: 0, stdout: text, stderr: "")
            }
            return CommandResult(exitCode: 0, stdout: Self.reply(command, at: workingDirectory ?? "", &state), stderr: "")
        }
    }

    /// Fixo durante a execução: num repositório, reler um commit não muda a data dele.
    private static let now = Date.now.timeIntervalSince1970

    private static func reply(_ command: [String], at directory: String, _ state: inout State) -> String {
        func seconds(_ ago: Int) -> String { String(Int(now) - ago) }
        switch command[0] {
        case "rev-parse": return directory + "\n"
        case "status" where state.worktrees.contains { $0.path == directory } && directory != root:
            let branch = state.worktrees.first { $0.path == directory }?.branch ?? ""
            return "# branch.head \(branch)\u{0}" + (state.worktreeFiles[directory] ?? []).map { "? \($0.path)\u{0}" }.joined()
        case "worktree" where command.dropFirst().first == "list":
            return state.worktrees.map { "worktree \($0.path)\u{0}branch refs/heads/\($0.path == root ? state.branch : $0.branch)\u{0}\u{0}" }.joined()
        case "worktree" where command.dropFirst().first == "remove":
            state.worktrees.removeAll { $0.path == command.last }
        case "rev-list":
            let source = command.first { $0.contains("..") }?.components(separatedBy: "..refs/heads/").last ?? ""
            return "\(state.commitsAhead[source, default: 0])\n"
        case "for-each-ref" where command.contains { $0.contains("ahead-behind") }:
            return state.commitsAhead.map { "refs/heads/\($0.key)\u{0}\($0.value) 0\n" }.joined()
        case "status":
            guard directory == root else { return "# branch.head main\u{0}1 .M N... 100644 100644 100644 a b Package.swift\u{0}" }
            return status(state)
        case "diff" where command.contains("--name-status"), "diff-tree" where command.contains("--name-status"):
            return commitFiles.map { "\($0.0)\u{0}" + ($0.1.map { "\($0)\u{0}" } ?? "") + "\($0.2)\u{0}" }.joined()
        case "diff" where command.contains("--end-of-options") && command.contains("--numstat"), "diff-tree":
            return commitFiles.map { "\($0.3)\t\($0.4)\t" + ($0.1.map { "\u{0}\($0)\u{0}" } ?? "") + "\($0.2)\u{0}" }.joined()
        case "show" where command.contains("-s"):
            return "Reúne branch, commit, diff e conflitos numa tela só.\n\nO diff ganha blocos navegáveis e autoria por linha.\n"
        case "diff" where command.contains("--numstat"):
            guard directory == root else { return "" }
            let staged = command.contains("--cached")
            return state.files.compactMap { file -> String? in
                let code = file.state.prefix(staged ? 1 : 2).last
                guard file.state != "??", file.state != "UU", code != "." else { return nil }
                let totals = staged ? file.staged : file.pending
                let name = file.original.map { "\u{0}\($0)\u{0}\(file.path)" } ?? file.path
                return "\(totals.0)\t\(totals.1)\t\(name)\u{0}"
            }.joined()
        case "diff", "show": return diff
        case "blame": return blame
        case "log" where command.contains("--follow"):
            return [("a4f91c2d00", "Ana Lima", 7200, "feat(git): adiciona painel de controle de código-fonte", "M"),
                    ("8b2e110a00", "Ana Lima", 26 * 3600, "feat(git): prepara estrutura para stage por bloco", "M"),
                    ("72d1b8e200", "Marina Reis", 4 * 86_400, "fix(diff): corrige rolagem horizontal", "M"),
                    ("91a3d02300", "Marina Reis", 9 * 86_400, "chore: versão 0.9.0", "A")].map {
                "\u{1}\($0.0)\u{0}\u{0}\($0.1)\u{0}\(seconds($0.2))\u{0}\($0.3)\u{0}\n\($0.4)\u{0}\(command.last ?? "")\u{0}"
            }.joined()
        case "stash" where command.dropFirst().first == "list":
            if command.contains("--format=%H%x00%ct") { return state.stashes.map { "\($0.0)\u{0}\(seconds($0.2))\u{0}" }.joined() }
            return state.stashes.enumerated().map { "stash@{\($0.offset)}\u{0}\($0.element.0)\u{0}\($0.element.1)\u{0}" }.joined()
        case "remote": return state.remotes.map { $0 + "\n" }.joined()
        case "ls-files": return "i/lf    w/lf    attr/  \tarquivo\n"
        case "log" where command.contains("-1"): return "a4f91c2d00\u{0}\(state.message)\n"
        case "log" where command.contains { $0.contains("..refs/heads/") }:
            let source = command.first { $0.contains("..") }?.components(separatedBy: "..refs/heads/").last ?? ""
            return history.filter(\.isCurrent).prefix(state.commitsAhead[source, default: 0]).map {
                "\($0.id)\u{0}\($0.parents)\u{0}\($0.references)\u{0}\($0.author)\u{0}\(seconds($0.ago))\u{0}\($0.subject)\u{0}"
            }.joined()
        case "log":
            return history.filter { command.contains("--branches") || $0.isCurrent }.map {
                "\($0.id)\u{0}\($0.parents)\u{0}\($0.references)\u{0}\($0.author)\u{0}\(seconds($0.ago))\u{0}\($0.subject)\u{0}"
            }.joined()
        case "for-each-ref" where command.contains("--contains"): return ""
        case "for-each-ref":
            let refs = [("heads/feat/git-source-control", 600), ("heads/main", 7200), ("heads/fix/diff-scroll", 90_000), ("remotes/origin/main", 7200),
                        ("remotes/origin/feat/teams-connector", 180_000), ("remotes/origin/feat/git-source-control", 86_400),
                        ("tags/v0.9.0", 600_000), ("tags/v0.8.2", 1_900_000)]
            return refs.map { "refs/\($0.0)\u{0}\(seconds($0.1))\u{0}\n" }.joined()
        case "add":
            change(&state, command) { $0 == "??" ? "A." : $0 == "UU" ? "M." : String($0.suffix(1)) + "." }
        case "reset" where command.contains("--"):
            change(&state, command) { $0 == "A." ? "??" : "." + $0.prefix(1) }
        case "commit": state.files.removeAll { $0.state.hasSuffix(".") }
        case "restore", "clean":
            let paths = Set(command)
            state.files.removeAll { paths.contains($0.path) }
        case "rm": change(&state, command) { _ in "D." }
        case "switch": state.branch = command.last ?? ""
        default: break
        }
        return ""
    }

    private static func change(_ state: inout State, _ command: [String], _ body: (String) -> String) {
        let paths = Set(command)
        for index in state.files.indices where paths.contains(state.files[index].path) {
            var file = state.files[index]
            file.state = body(file.state)
            (file.staged, file.pending) = (file.pending, file.staged)
            state.files[index] = file
        }
    }

    private static func status(_ state: State) -> String {
        var text = "# branch.head \(state.branch)\u{0}"
        if let upstream = state.upstream {
            text += "# branch.upstream \(upstream)\u{0}# branch.ab +\(state.ahead) -\(state.behind)\u{0}"
        }
        for file in state.files {
            switch file.state {
            case "??": text += "? \(file.path)\u{0}"
            case "UU": text += "u UU N... 1 1 1 1 a b c \(file.path)\u{0}"
            default:
                if let original = file.original { text += "2 \(file.state) N... 1 1 1 a b R95 \(file.path)\u{0}\(original)\u{0}" }
                else { text += "1 \(file.state) N... 1 1 1 a b \(file.path)\u{0}" }
            }
        }
        return text
    }

    // As três versões do arquivo em conflito, com dois conflitos e três mudanças de um lado só.
    private static let conflictBase = conflict(
        header: "", fields: "    private var sidebarWidth: CGFloat { 340 }\n    @State private var showTree = false\n",
        identifier: "", button: conflictOldButton)
    private static let conflictCurrent = conflict(
        header: "    @State private var compactHeader = true\n",
        fields: "    private var sidebarWidth: CGFloat { 312 }\n    @State private var viewMode: ChangeListMode = .tree\n    @State private var showBlameGutter = false\n",
        identifier: "", button: """
                Button("Preparar todas") {
                    Task { await git.stageAll(at: root) }
                }
                .keyboardShortcut("a", modifiers: [.command, .shift])

        """)
    private static let conflictIncoming = conflict(
        header: "", fields: "    private var sidebarWidth: CGFloat { 390 }\n    @State private var showTree = false\n",
        identifier: "            .accessibilityIdentifier(\"git-header-actions\")\n", button: """
                Button("Preparar") {
                    Task { await git.prepare(changes, at: root) }
                }

        """)
    private static let conflictOldButton = """
                Button("Preparar") {
                    Task { await git.prepareAndCommit(changes, at: root) }
                }

        """
    private static let conflictWorking = "<<<<<<< HEAD\n\(conflictCurrent)=======\n\(conflictIncoming)>>>>>>> main\n"

    private static func conflict(header: String, fields: String, identifier: String, button: String) -> String {
        """
        import SwiftUI
        import Domain

        struct GitView: View {
            @Environment(AppModel.self) private var model
        \(header)
            private var git: GitController { model.git }
        \(fields)
            private var headerActions: some View {
                HStack { stageButton }
        \(identifier)    }

            private var stageButton: some View {
        \(button)    }
        }

        """
    }

    /// Autoria do arquivo em disco, com as linhas do lado novo do diff.
    private static var blame: String {
        let lines = GitDiff(diff).hunks.flatMap(\.lines).reduce(into: [Int: GitDiff.Line]()) { known, line in
            if let number = line.newNumber { known[number] = line }
        }
        let now = Int(Date.now.timeIntervalSince1970)
        return (1...100).map { number in
            let line = lines[number]
            let isLocal = line?.kind == .added
            let marina = number % 3 == 0
            let id = isLocal ? String(repeating: "0", count: 40) : marina ? "72d1b8e200" : "8b2e110a00"
            return """
            \(id) \(number) \(number) 1
            author \(marina ? "Marina Reis" : "Ana Lima")
            author-time \(now - (marina ? 4 : 1) * 86_400)
            summary \(marina ? "fix(diff): corrige rolagem horizontal" : "feat(git): prepara estrutura para stage por bloco")
            \t\(line?.text ?? "")

            """
        }.joined()
    }

    private struct Entry: Sendable {
        var id: String
        var parents: String
        var references = ""
        var author = "Ana Lima"
        var ago: Int
        var subject: String
        var isCurrent = true
    }

    private static let history = [
        Entry(id: "a4f91c2d00", parents: "8b2e110a00", references: "HEAD -> refs/heads/feat/git-source-control", ago: 7200,
              subject: "feat(git): adiciona painel de controle de código-fonte"),
        Entry(id: "f3c7720b00", parents: "4e1c90a100", references: "refs/remotes/origin/feat/teams-connector", author: "Rafael Souza", ago: 9000,
              subject: "feat(teams): lê menções do canal", isCurrent: false),
        Entry(id: "8b2e110a00", parents: "4e1c90a100", references: "refs/remotes/origin/feat/git-source-control", ago: 26 * 3600,
              subject: "feat(git): prepara estrutura para stage por bloco"),
        Entry(id: "4e1c90a100", parents: "72d1b8e200 c91d4e7700", references: "refs/remotes/origin/main, refs/remotes/origin/HEAD, refs/heads/main",
              author: "Marina Reis", ago: 2 * 86_400, subject: "Merge branch 'feat/teams-connector'"),
        Entry(id: "c91d4e7700", parents: "b0a8f31c00", author: "Rafael Souza", ago: 3 * 86_400, subject: "feat(teams): conecta com MSAL"),
        Entry(id: "72d1b8e200", parents: "91a3d02300", references: "refs/heads/fix/diff-scroll", author: "Marina Reis", ago: 4 * 86_400,
              subject: "fix(diff): corrige rolagem horizontal"),
        Entry(id: "b0a8f31c00", parents: "91a3d02300", author: "Rafael Souza", ago: 5 * 86_400, subject: "feat(teams): esqueleto do conector"),
        Entry(id: "91a3d02300", parents: "", references: "tag: refs/tags/v0.9.0", author: "Marina Reis", ago: 9 * 86_400, subject: "chore: versão 0.9.0"),
    ]

    /// Estado, nome anterior, caminho e totais dos arquivos de um commit.
    private static let commitFiles: [(String, String?, String, Int, Int)] = [
        ("M", nil, "App/Features/Git/GitController.swift", 42, 9), ("A", nil, "App/Features/Git/GitSidebar.swift", 196, 0),
        ("R091", "App/Features/Git/GitPanel.swift", "App/Features/Git/GitView.swift", 18, 31), ("D", nil, "App/Features/Git/LegacyGitSheet.swift", 0, 74),
    ]

    /// Arquivo em disco coerente com o lado novo do diff.
    static let diffWorking: String = {
        let lines = GitDiff(diff).hunks.flatMap(\.lines).reduce(into: [Int: String]()) { known, line in
            if let number = line.newNumber { known[number] = line.text }
        }
        return (1...100).map { (lines[$0] ?? "// linha \($0)") + "\n" }.joined()
    }()

    private static let diff = """
    diff --git a/App/Features/Git/GitController.swift b/App/Features/Git/GitController.swift
    --- a/App/Features/Git/GitController.swift
    +++ b/App/Features/Git/GitController.swift
    @@ -22,4 +22,6 @@ final class GitController
         private(set) var repository: String?
    -    private(set) var diffText = ""
    +    private(set) var diffHunks: [GitDiffHunk] = []
    +    private(set) var diffLayout: DiffLayout = .sideBySide
    +    private(set) var showBlame = false
         private(set) var isSyncing = false
         private(set) var lastError: String?
    @@ -88,3 +91,3 @@ func stageHunk(_ hunk: GitDiffHunk)
         func stageAll(at root: String) async {
    -        await reloadStatus()
    +        await reloadStatus(preservingSelection: true)
         }

    """
}
