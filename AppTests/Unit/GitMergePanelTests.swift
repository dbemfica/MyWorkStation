import Testing
import Foundation
import Domain

/// Resolução de conflitos no controlador, com um repositório em memória.
@MainActor
@Suite("Git: conflitos")
struct GitMergePanelTests {
    private let root = SampleGit.root
    private let path = "App/Features/Git/GitView.swift"

    private func opened(_ sample: SampleGit) async throws -> (GitController, GitChange, GitMergeSession) {
        let git = GitController(git: sample.port)
        await git.setWorkspace(root)
        await git.showDiff()
        let change = try #require(git.statuses[root]?.changes.first { $0.group == .conflict })
        await git.select(change, at: root)
        await git.openMerge(change, at: root)
        return (git, change, try #require(git.mergeSession(change, at: root)))
    }

    @Test("abre com dois conflitos e três mudanças de um lado só")
    func opens() async throws {
        let (git, _, session) = try await opened(SampleGit())
        #expect(session.merge?.conflictCount == 2)
        #expect(session.merge?.pendingChanges == 3)
        #expect(session.freeText == nil)
        #expect(session.result == nil)
        #expect(git.error == nil)
    }

    @Test("faltando decisão, aplicar não grava nada")
    func incomplete() async throws {
        let sample = SampleGit()
        let (git, change, _) = try await opened(sample)
        await git.applyMerge(change, at: root)
        #expect(sample.actions.isEmpty)
        #expect(sample.state.withLock { $0.working.isEmpty })
    }

    @Test("as decisões continuam ao trocar de aba e na releitura periódica, sem ler o conflito de novo")
    func keepsProgress() async throws {
        let sample = SampleGit()
        let (git, change, session) = try await opened(sample)
        session.merge?.applyChanges()
        let other = try #require(git.statuses[root]?.changes.first { $0.group == .pending })
        await git.select(other, at: root)
        await git.refresh(quietly: true)
        await git.select(change, at: root)
        await git.openMerge(change, at: root)
        #expect(git.mergeSession(change, at: root) === session)
        #expect(session.merge?.pendingChanges == 0)
        #expect(sample.commands.count { $0[0] == "merge-file" } == 1)
    }

    @Test("aplicar grava, prepara, solta a resolução e mostra o arquivo preparado")
    func applies() async throws {
        let sample = SampleGit()
        let (git, change, session) = try await opened(sample)
        session.merge?.accept(.incoming)
        await git.applyMerge(change, at: root)
        #expect(sample.actions.map(\.first) == ["add"])
        #expect(sample.state.withLock { $0.working[path] }?.contains("CGFloat { 390 }") == true)
        #expect(git.mergeSession(change, at: root) == nil)
        #expect(git.selectedChange?.group == .staged)
    }

    @Test("com o arquivo mudado no disco, avisa, não grava e mantém as decisões")
    func stale() async throws {
        let sample = SampleGit()
        let (git, change, session) = try await opened(sample)
        session.merge?.accept(.current)
        sample.update { $0.working["App/Features/Git/GitView.swift"] = "outra coisa\n" }
        await git.applyMerge(change, at: root)
        #expect(git.error != nil)
        #expect(sample.actions.isEmpty)
        #expect(session.merge?.isComplete == true)
        await git.reloadMerge(change, at: root)
        #expect(session.freeText == "outra coisa\n")
    }

    @Test("editado fora do app abre com o texto atual e só aplica sem marcadores")
    func editedOutside() async throws {
        let sample = SampleGit { $0.working["App/Features/Git/GitView.swift"] = "<<<<<<< HEAD\nx\n=======\ny\n>>>>>>> main\nmeu\n" }
        let (git, change, session) = try await opened(sample)
        #expect(session.freeText?.contains("meu") == true)
        #expect(session.result == nil)
        session.freeText = "x\nmeu\n"
        await git.applyMerge(change, at: root)
        #expect(sample.state.withLock { $0.working[path] } == "x\nmeu\n")
    }

    @Test("excluído num dos lados só sai do disco depois da confirmação")
    func deleted() async throws {
        let sample = SampleGit { $0.deletedByIncoming = ["App/Features/Git/GitView.swift"] }
        let (git, change, session) = try await opened(sample)
        #expect(session.isDeleted)
        let request = GitConfirmation(root: root, kind: .removeConflict(change, original: session.conflict?.working))
        #expect(request.isDestructive)
        #expect(sample.actions.isEmpty)
        await git.perform(request)
        #expect(sample.actions.map(\.first) == ["rm"])
        #expect(!git.hasConflicts)
    }

    @Test("no rebase os nomes acompanham a inversão que o Git faz")
    func names() {
        #expect(GitMergeNames(isRebase: false).title(.incoming) == "Versão recebida")
        #expect(GitMergeNames(isRebase: true).title(.incoming) == "Seu commit")
        #expect(GitMergeNames(isRebase: true).inline(.current) == "base do rebase")
    }

    @Test("a divisória mantém um mínimo para cada parte")
    func share() {
        let screen = GitScreenModel()
        screen.mergeShare = 2
        #expect(screen.mergeShare == 0.8)
        screen.mergeShare = -1
        #expect(screen.mergeShare == 0.2)
    }
}
