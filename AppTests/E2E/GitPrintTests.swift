import Foundation
import Testing
import Domain
import Adapters

/// Gera imagens da tela do Git para revisão visual. Só roda quando a pasta de saída é informada em
/// `TEST_RUNNER_MW_PRINTS`; na suíte normal fica desligado.
@MainActor
@Suite("Prints do Git", .serialized, .enabled(if: ProcessInfo.processInfo.environment["MW_PRINTS"] != nil))
struct GitPrintTests {
    private func print(_ name: String, size: CGSize = CGSize(width: 1280, height: 820), git: SampleGit = SampleGit(),
                       _ prepare: (HeadlessApp, GitController) async throws -> Void = { _, _ in }) async throws {
        try await HeadlessApp.run(size: size, git: git.port) { app in
            let controller = app.model.git
            await controller.setWorkspace(SampleGit.root)
            await controller.open(SampleGit.otherRoot)
            await controller.focus(SampleGit.root)
            try await app.press("Git")
            try await app.waitUntil("detalhes do repositório") { controller.details[SampleGit.root]?.stashes.isEmpty == false  }
            try await prepare(app, controller)
            // Deixa as animações e o carregamento do grafo assentarem antes do retrato.
            for _ in 0..<15 { try await Task.sleep(for: .milliseconds(40)); app.window.contentView?.layoutSubtreeIfNeeded() }
            let folder = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MW_PRINTS"]))
            try app.snapshot().write(to: folder.appendingPathComponent(name + ".png"))
        }
    }

    private static let clean = SampleGit.files.filter { $0.state != "UU" }

    private func selectPending(_ git: GitController) async {
        if let change = git.statuses[SampleGit.root]?.changes.first(where: { $0.group == .pending }) { await git.select(change, at: SampleGit.root) }
    }

    @Test func main() async throws { try await print("1-principal") { _, git in await selectPending(git) } }

    @Test func compact() async throws {
        try await print("1-largura-720", size: CGSize(width: 720, height: 820)) { _, git in await selectPending(git) }
    }

    @Test func tree() async throws {
        try await print("1-arvore") { _, git in git.screen.showsTree = true; await selectPending(git) }
    }

    @Test func filter() async throws {
        try await print("1-filtro-preparados") { _, git in git.screen.filter = .staged }
    }

    @Test func amend() async throws {
        try await print("1-emendar", git: SampleGit(files: Self.clean)) { _, git in
            git.screen.setAmending(true, at: SampleGit.root)
            git.draft = "feat(git): adiciona painel de controle de código-fonte com stage por bloco e linha"
        }
    }

    @Test func stashes() async throws {
        try await print("1-stashes", git: SampleGit(files: Array(Self.clean.prefix(3)))) { _, git in git.screen.toggle(.stashes) }
    }

    @Test func branches() async throws { try await print("1-branches") { _, git in git.screen.sheet = .branches } }

    @Test func newStash() async throws { try await print("1-novo-stash") { _, git in git.screen.sheet = .newStash } }

    @Test func discard() async throws {
        try await print("1-descartar") { _, git in
            let pending = git.statuses[SampleGit.root]?.changes.filter { $0.group == .pending } ?? []
            git.screen.confirmation = GitConfirmation(root: SampleGit.root, kind: .discard(pending))
        }
    }

    @Test func cleanTree() async throws {
        try await print("1-limpo", git: SampleGit(files: [])) { _, git in git.notify("Commit a4f91c2 criado e enviado.", .good) }
    }

    // MARK: - Entrega 2: diff e abas

    private func openTabs(_ git: GitController) async {
        let changes = git.statuses[SampleGit.root]?.changes ?? []
        for name in ["tokens.json", "RailView.swift", "GitController.swift"] {
            if let change = changes.first(where: { $0.name == name }) { await git.select(change, at: SampleGit.root) }
        }
    }

    @Test func diffSplit() async throws {
        try await print("2-lado-a-lado", git: SampleGit(files: Self.clean)) { _, git in await openTabs(git) }
    }

    /// Uma linha apagada, uma digitada e a edição ainda não salva.
    @Test(arguments: [1280, 1000]) func diffEditing(width: Int) async throws {
        try await print("2-editando-\(width)", size: CGSize(width: width, height: 820), git: SampleGit(files: Self.clean)) { app, git in
            await openTabs(git)
            let content = try #require(app.window.contentView)
            let block = try await app.wait("editor do bloco") { HeadlessApp.view(GitSplitHunkView.self, in: content) }
            block.new.insertText("", replacementRange: (block.new.string as NSString).range(of: "    private(set) var showBlame = false\n"))
            block.new.insertText("    // digitado agora\n", replacementRange: NSRange(location: 0, length: 0))
        }
    }

    @Test func diffInline() async throws {
        try await print("2-em-linha-com-linhas-escolhidas", git: SampleGit(files: Self.clean)) { app, git in
            git.screen.isSplit = false
            await openTabs(git)
            for _ in 0..<2 {
                _ = try await app.wait("linha a escolher") { app.button("Selecionar linha") }
                try await app.press("Selecionar linha")
            }
        }
    }

    @Test func diffBlame() async throws {
        try await print("2-autoria", git: SampleGit(files: Self.clean)) { app, git in
            git.screen.showsBlame = true
            await openTabs(git)
            try await app.waitUntil("autoria") { app.text(containing: "Ana Lima") != nil }
        }
    }

    @Test func diffWrap() async throws {
        try await print("2-quebra-de-linha-720", size: CGSize(width: 720, height: 820), git: SampleGit(files: Self.clean)) { _, git in
            git.screen.wrapsLines = true
            await openTabs(git)
        }
    }

    @Test func fileHistory() async throws {
        try await print("2-historico-do-arquivo", git: SampleGit(files: Self.clean)) { _, git in
            await openTabs(git)
            git.screen.sheet = .fileHistory(path: "App/Features/Git/GitController.swift")
        }
    }

    @Test func revision() async throws {
        try await print("2-commit-pelo-historico", git: SampleGit(files: Self.clean)) { _, git in
            await openTabs(git)
            let path = "App/Features/Git/GitController.swift"
            if let revision = try await git.revisions(of: path, at: SampleGit.root).dropFirst().first {
                await git.show(.revision(revision), at: SampleGit.root)
            }
        }
    }

    @Test func revertHunk() async throws {
        try await print("2-reverter-bloco", git: SampleGit(files: Self.clean)) { app, git in
            await openTabs(git)
            _ = try await app.wait("diff") { app.button("Reverter bloco…") }
            if let change = git.selectedChange, let patch = git.diff {
                git.screen.confirmation = GitConfirmation(root: SampleGit.root, kind: .revertHunk(0, lines: [], patch: patch, change: change))
            }
        }
    }

    // MARK: - Entrega 3: conflitos

    private static let conflictPath = "App/Features/Git/GitView.swift"

    private func openConflict(_ git: GitController) async throws -> GitMergeSession {
        let change = try #require(git.statuses[SampleGit.root]?.changes.first { $0.group == .conflict })
        await git.select(change, at: SampleGit.root)
        await git.openMerge(change, at: SampleGit.root)
        return try #require(git.mergeSession(change, at: SampleGit.root))
    }

    @Test func conflictPending() async throws { try await print("3-conflito-pendente") { _, git in _ = try await openConflict(git) } }

    @Test func conflictOneSide() async throws {
        try await print("3-um-lado-aplicado") { _, git in
            git.screen.mergeShare = 0.36
            let session = try await openConflict(git)
            let first = try #require(session.merge?.chunks.first { $0.kind == .conflict })
            session.merge?.applyChanges(from: .current)
            session.merge?.apply(.current, to: first.id)
        }
    }

    @Test func conflictResolved() async throws {
        try await print("3-tudo-resolvido") { _, git in
            git.screen.mergeShare = 0.36
            let session = try await openConflict(git)
            session.merge?.applyChanges()
            for chunk in session.merge?.chunks.filter({ $0.kind == .conflict }) ?? [] {
                session.merge?.apply(.current, to: chunk.id)
                session.merge?.ignore(.incoming, in: chunk.id)
            }
        }
    }

    @Test func conflictDeleted() async throws {
        try await print("3-excluido-em-um-lado", git: SampleGit { $0.deletedByIncoming = [Self.conflictPath]; $0.working[Self.conflictPath] = "import SwiftUI\n\nstruct GitView: View {\n    var body: some View { Text(\"Git\") }\n}\n" }) { _, git in
            _ = try await openConflict(git)
        }
    }

    @Test func conflictEditedOutside() async throws {
        try await print("3-editado-fora-do-app", git: SampleGit { $0.working[Self.conflictPath] = "import SwiftUI\n\nstruct GitView: View {\n    private var sidebarWidth: CGFloat { 312 }\n}\n" }) { _, git in
            _ = try await openConflict(git)
        }
    }

    @Test func conflictCompact() async throws {
        try await print("3-conflito-720", size: CGSize(width: 720, height: 820)) { _, git in _ = try await openConflict(git) }
    }

    // MARK: - Entrega 4: grafo, commit e atalhos

    private static let few = Array(clean.prefix(2))

    private func openCommit(_ id: String, _ git: GitController) async throws {
        let entry = try #require(try await git.log(at: SampleGit.root).first { $0.id.hasPrefix(id) })
        await git.show(.revision(entry), at: SampleGit.root)
    }

    @Test func graph() async throws {
        try await print("4-grafo-e-commit", git: SampleGit(files: Self.few)) { _, git in try await openCommit("a4f91c2", git) }
    }

    @Test func graphMerge() async throws {
        try await print("4-commit-de-merge", git: SampleGit(files: Self.few)) { _, git in
            git.screen.sidebarWidth = 440
            try await openCommit("4e1c90a", git)
        }
    }

    @Test func graphCurrent() async throws {
        try await print("4-grafo-so-branch-atual", git: SampleGit(files: Self.few)) { _, git in git.screen.showsAllBranches = false }
    }

    @Test func commitFile() async throws {
        try await print("4-arquivo-do-commit", git: SampleGit(files: Self.few)) { app, git in
            try await openCommit("a4f91c2", git)
            _ = try await app.wait("arquivo do commit") { app.button("Abrir App/Features/Git/GitController.swift neste commit") }
            try await app.press("Abrir App/Features/Git/GitController.swift neste commit")
        }
    }

    @Test func shortcuts() async throws {
        try await print("4-atalhos", git: SampleGit(files: Self.few)) { _, git in git.screen.sheet = .shortcuts }
    }

    @Test func commitCompact() async throws {
        try await print("4-commit-720", size: CGSize(width: 720, height: 820), git: SampleGit(files: Self.few)) { _, git in try await openCommit("a4f91c2", git) }
    }

    @Test func compare() async throws {
        try await print("4-comparar-com-head", git: SampleGit(files: Self.few)) { _, git in
            git.screen.sheet = .compare(GitReference(name: "main", kind: .branch))
        }
    }
}
