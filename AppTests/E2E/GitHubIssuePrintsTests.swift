import AppKit
import Foundation
import Testing

/// A captura compara o layout montado em duas larguras, em janela fora da tela.
@MainActor
@Suite(.serialized)
struct GitHubIssuePrintsTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MW_GITHUB_PRINTS"] != nil), arguments: [1280, 720])
    func rendersIssueSections(width: Int) async throws {
        let folder = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MW_GITHUB_PRINTS"]))
        try await HeadlessApp.run(size: CGSize(width: width, height: 1450)) { app in
            try await app.connect("GitHub")
            try await app.press("GitHub")
            try await app.waitUntil("issues e tipos carregados") {
                app.model.gitHub.hasLoaded && app.model.gitHub.issueTypes == ["Bug", "Feature", "Task"]
                    && app.text(containing: "Concluídas na semana passada") != nil
            }
            app.window.contentView?.layoutSubtreeIfNeeded()
            try app.snapshot(scale: 1).write(to: folder.appendingPathComponent("github-issues-\(width).png"))
        }
    }
}
