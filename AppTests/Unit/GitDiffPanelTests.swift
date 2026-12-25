import Testing
import Foundation
import SwiftUI
import Domain
import Adapters

/// Abas, opções do diff e reversão no controlador, com um repositório em memória.
@MainActor
@Suite("Git: diff e abas")
struct GitDiffPanelTests {
    private let root = SampleGit.root
    private static let clean = SampleGit.files.filter { $0.state != "UU" }

    private func opened(_ sample: SampleGit) async -> GitController {
        let git = GitController(git: LocalGit(runner: sample))
        await git.setWorkspace(root)
        await git.showDiff()
        return git
    }

    private func change(_ name: String, in git: GitController) throws -> GitChange {
        try #require(git.statuses[root]?.changes.first { $0.name == name })
    }

    @Test("preparar o arquivo mantém a aba aberta nele, agora no grupo preparado")
    func tabFollowsTheFile() async throws {
        let git = await opened(SampleGit(files: Self.clean))
        let change = try change("GitController.swift", in: git)
        await git.select(change, at: root)
        await git.changePreparation([change], group: .pending, at: root)
        #expect(git.openTabs.items.count == 1)
        #expect(git.selectedChange?.group == .staged)
        #expect(git.diff != nil)
    }

    @Test("só abrir uma aba leva o teclado ao diff; a releitura periódica não tira o foco da mensagem")
    func focusRequests() async throws {
        let git = await opened(SampleGit(files: Self.clean))
        await git.select(try change("GitController.swift", in: git), at: root)
        let requests = git.screen.focusRequest
        await git.refresh(quietly: true)
        await git.refresh()
        #expect(git.screen.focusRequest == requests)
    }

    @Test("fechar a aba ativa carrega o diff da vizinha; fechar a última limpa a área")
    func closing() async throws {
        let git = await opened(SampleGit(files: Self.clean))
        let first = try change("tokens.json", in: git), second = try change("GitController.swift", in: git)
        await git.select(first, at: root)
        await git.select(second, at: root)
        await git.close(.change(second), at: root)
        #expect(git.selectedChange == first)
        #expect(git.diff != nil)
        await git.close(.change(first), at: root)
        #expect(git.openTabs.items.isEmpty)
        #expect(git.diff == nil)
    }

    @Test("ignorar espaços consulta o diff de novo com a opção do Git")
    func whitespace() async throws {
        let sample = SampleGit(files: Self.clean)
        let git = await opened(sample)
        await git.select(try change("GitController.swift", in: git), at: root)
        await git.setIgnoresWhitespace(true)
        #expect(sample.commands.last { $0[0] == "diff" && !$0.contains("--numstat") }?.contains("-w") == true)
    }

    @Test("reverter bloco só roda depois da confirmação e é barrado com um agente na pasta")
    func revert() async throws {
        let sample = SampleGit(files: Self.clean)
        let git = await opened(sample)
        let change = try change("GitController.swift", in: git)
        await git.select(change, at: root)
        let request = GitConfirmation(root: root, kind: .revertHunk(0, lines: [], patch: try #require(git.diff), change: change))
        #expect(request.isDestructive)
        git.isCheckoutBusy = { _ in true }
        await git.perform(request)
        #expect(sample.actions.isEmpty)
        #expect(git.error != nil)
        git.isCheckoutBusy = { _ in false }
        await git.perform(request)
        #expect(sample.actions.map { Array($0.prefix(2)) } == [["apply", "--reverse"]])
    }

    @Test("o commit aberto numa aba não é lido de novo pela consulta periódica")
    func revisionIsReadOnce() async throws {
        let sample = SampleGit(files: Self.clean)
        let git = await opened(sample)
        let revision = try #require(try await git.revisions(of: "a.swift", at: root).first)
        await git.show(.revision(revision), at: root)
        await git.refresh(quietly: true)
        #expect(git.diff != nil)
        #expect(git.selectedChange == nil)
        #expect(sample.commands.count { $0[0] == "show" } == 1)
    }

    // MARK: - Documento

    private let patch = "--- a/x\n+++ b/x\n@@ -1,3 +1,3 @@ func demo()\n /* início\n-let total = 1\r\n+let count = 1\r\n fim */\n"

    @Test("o documento guarda o texto, sem o retorno de carro, e destaca só o que mudou")
    func document() {
        let document = GitDiffDocument(patch, path: "x.py")
        #expect(document.totals == GitLineTotals(added: 1, removed: 1))
        let added = document.hunks[0].lines[2].text
        #expect(String(added.characters) == "let count = 1")
        let marked = added.runs.filter { $0.swiftUI.backgroundColor != nil }.map { String(added[$0.range].characters) }
        #expect(marked.joined() == "count")
        #expect(document.unifiedRows.count == 5)
        #expect(document.splitRows.count == 4)
    }

    @Test("um comentário de várias linhas mantém a cor em todas elas")
    func multilineSyntax() {
        let lines = GitDiffDocument(patch, path: "x.swift").hunks[0].lines
        #expect(lines.allSatisfy { line in line.text.runs.allSatisfy { $0.swiftUI.foregroundColor == Palette.syntaxComment } })
    }

    @Test("o diff de um arquivo Go sai colorido nos dois lados")
    func goSyntax() {
        let patch = "--- a/x.go\n+++ b/x.go\n@@ -1,2 +1,2 @@\n func a() {\n-return 1\n+return 2\n"
        for line in GitDiffDocument(patch, path: "x.go").hunks[0].lines {
            #expect(line.text.runs.first?.swiftUI.foregroundColor == Palette.syntaxKeyword)
        }
    }

    @Test("diff acima do limite não é analisado")
    func tooLarge() {
        let document = GitDiffDocument(patch + String(repeating: "+x\n", count: 200_000), path: "x")
        #expect(document.isTooLarge)
        #expect(document.hunks.isEmpty)
    }
}
