import Foundation
import Testing
import Domain
import Adapters

/// Imagens do merge para revisão visual. Como em `GitPrintTests`, só roda com `TEST_RUNNER_MW_PRINTS`.
@MainActor
@Suite("Prints do merge", .serialized, .enabled(if: ProcessInfo.processInfo.environment["MW_PRINTS"] != nil))
struct GitMergePrintTests {
    private static let source = "feat/git-merge"

    private func print(_ name: String, size: CGSize = CGSize(width: 1280, height: 820), at folder: String = SampleGit.mergeFolder,
                       sample: SampleGit = .merging(), _ prepare: (HeadlessApp, GitController) async throws -> Void = { _, _ in }) async throws {
        try await HeadlessApp.run(size: size, git: sample.port) { app in
            let git = app.model.git
            await git.setWorkspace(folder)
            try await app.press("Git")
            try await app.waitUntil("detalhes") { git.details[folder]?.mergeDestination != nil }
            try await prepare(app, git)
            for _ in 0..<15 { try await Task.sleep(for: .milliseconds(40)); app.window.contentView?.layoutSubtreeIfNeeded() }
            let output = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MW_PRINTS"]))
            try app.snapshot().write(to: output.appendingPathComponent(name + ".png"))
        }
    }

    private func openSheet(_ git: GitController) { git.screen.sheet = .merge(source: Self.source) }

    @Test func card() async throws { try await print("5-merge-cartao") }

    @Test func cardCompact() async throws { try await print("5-merge-cartao-720", size: CGSize(width: 720, height: 820)) }

    @Test func sheet() async throws { try await print("5-merge-folha") { _, git in openSheet(git) } }

    @Test func conflicts() async throws {
        try await print("5-merge-conflitos-previstos", sample: .merging { $0.mergeConflict = "App/Features/Git/GitView.swift" }) { _, git in openSheet(git) }
    }

    @Test func blocked() async throws {
        try await print("5-merge-bloqueado", sample: .merging { $0.files = [SampleGit.files[3], SampleGit.files[4]] }) { _, git in openSheet(git) }
    }

    @Test func pendingInSource() async throws {
        try await print("5-merge-sem-commit-na-origem", sample: .merging { $0.worktreeFiles[SampleGit.mergeFolder] = [SampleGit.File(path: "novo", state: "??")] }) { _, git in openSheet(git) }
    }

    @Test func worktrees() async throws { try await print("5-merge-worktrees") { _, git in git.screen.sheet = .worktrees } }

    @Test func afterConflict() async throws {
        try await print("5-merge-resolvendo", sample: .merging { $0.mergeConflict = "App/Features/Git/GitView.swift" }) { _, git in
            _ = await git.merge(try await git.reviewMerge(Self.source, into: "main", at: SampleGit.mergeFolder))
        }
    }
}
