import Foundation
import Testing
import Domain

/// Edição do lado direito do diff no controlador, com repositório e disco em memória.
@MainActor
@Suite("Git: edição do diff")
struct GitDiffEditTests {
    private nonisolated static let path = "App/Features/Git/GitController.swift"
    private let root = SampleGit.root
    private let sample = SampleGit(files: SampleGit.files.filter { $0.state != "UU" })

    private func opened() async throws -> (GitController, GitChange, GitDiffDocument) {
        let git = GitController(git: sample.port)
        await git.setWorkspace(root)
        await git.showDiff()
        let change = try #require(git.statuses[root]?.changes.first { $0.path == Self.path })
        await git.select(change, at: root)
        return (git, change, GitDiffDocument(try #require(git.diff), path: change.path))
    }

    private var disk: String? { sample.state.withLock { $0.working[Self.path] } }
    private func withoutBlame(_ document: GitDiffDocument) -> String {
        document.hunks[0].source.newText.replacingOccurrences(of: "    private(set) var showBlame = false\n", with: "")
    }

    @Test("salvar grava o texto e guarda a sessão só até o diff novo aparecer")
    func save() async throws {
        let (git, change, document) = try await opened()
        git.edit(change, hunk: 0, text: withoutBlame(document), of: document, at: root)
        #expect(git.hasEdit(.change(change), at: root))
        #expect(disk == nil)
        await git.saveEdit(change, at: root)
        #expect(disk == SampleGit.diffWorking.replacingOccurrences(of: "    private(set) var showBlame = false\n", with: ""))
        #expect(git.editSession(change, at: root)?.phase == .saved)
        git.finishSavedEdit(change, at: root)
        #expect(git.editSession(change, at: root) == nil)
        #expect(!sample.actions.contains { ["add", "apply"].contains($0[0]) })
    }

    @Test("voltar ao texto original deixa de contar como edição; descartar também")
    func cleanAgain() async throws {
        let (git, change, document) = try await opened()
        git.edit(change, hunk: 0, text: "x", of: document, at: root)
        git.edit(change, hunk: 0, text: document.hunks[0].source.newText, of: document, at: root)
        #expect(!git.hasEdit(.change(change), at: root))
        git.edit(change, hunk: 1, text: "x", of: document, at: root)
        let revision = git.editRevision
        git.discardEdit(change, at: root)
        #expect(!git.hasEdit(.change(change), at: root))
        #expect(git.editRevision == revision + 1)
        #expect(disk == nil)
    }

    @Test("a consulta periódica e a troca de aba preservam o texto")
    func survives() async throws {
        let (git, change, document) = try await opened()
        git.edit(change, hunk: 0, text: "x", of: document, at: root)
        await git.refresh(quietly: true)
        for other in git.statuses[root]?.changes ?? [] where other.id != change.id { await git.select(other, at: root) }
        await git.select(change, at: root)
        #expect(git.editSession(change, at: root)?.texts == [0: "x"])
    }

    @Test("arquivo mudado no disco ou agente na pasta: nada é gravado e o texto fica")
    func failures() async throws {
        let (git, change, document) = try await opened()
        git.edit(change, hunk: 0, text: "x", of: document, at: root)
        git.isCheckoutBusy = { _ in true }
        await git.saveEdit(change, at: root)
        #expect(git.error != nil && disk == nil)
        git.isCheckoutBusy = { _ in false }
        sample.update { $0.working[Self.path] = "outro\n" }
        await git.saveEdit(change, at: root)
        #expect(git.error == "O conteúdo mudou. Revise a comparação atualizada.")
        #expect(disk == "outro\n")
        #expect(git.hasEdit(.change(change), at: root))
        #expect(git.editSession(change, at: root)?.phase == .editing)
    }

    @Test("com edição pendente, preparar é recusado com aviso")
    func preparationIsBlocked() async throws {
        let (git, change, document) = try await opened()
        var notices: [String] = []
        git.notify = { text, _ in notices.append(text) }
        git.edit(change, hunk: 0, text: "x", of: document, at: root)
        await git.changePreparation(git.statuses[root]?.changes.filter { $0.group == .pending } ?? [], group: .pending, at: root)
        #expect(!sample.actions.contains { $0[0] == "add" })
        #expect(notices == ["Salve ou descarte a edição de GitController.swift antes de preparar."])
    }

    @Test("fechar a aba com edição pede confirmação")
    func closing() async throws {
        let (git, change, document) = try await opened()
        git.edit(change, hunk: 0, text: "x", of: document, at: root)
        await git.close(.change(change), at: root)
        #expect(git.openTabs.items.count == 1)
        await git.perform(try #require(git.screen.confirmation))
        #expect(git.openTabs.items.isEmpty)
        #expect(git.editSession(change, at: root) == nil)
    }

    @Test("a edição sai, com aviso, quando a alteração deixa de existir")
    func vanished() async throws {
        let (git, change, document) = try await opened()
        var notices = 0
        git.notify = { _, _ in notices += 1 }
        git.edit(change, hunk: 0, text: "x", of: document, at: root)
        sample.update { state in state.files.removeAll { $0.path == Self.path } }
        await git.refresh(quietly: true)
        #expect(git.editSession(change, at: root) == nil)
        #expect(notices == 1)
    }
}
