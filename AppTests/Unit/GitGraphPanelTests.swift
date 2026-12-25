import Testing
import Foundation
import Domain
import Adapters

/// Grafo, página do commit e suas ações no controlador, com um repositório em memória.
@MainActor
@Suite("Git: grafo e commits")
struct GitGraphPanelTests {
    private let root = SampleGit.root
    private static let clean = SampleGit.files.filter { $0.state != "UU" }
    private final class Notices { var items: [(text: String, tone: Tone)] = [] }

    private func opened(_ sample: SampleGit) async -> (GitController, Notices) {
        let git = GitController(git: sample.port)
        let notices = Notices()
        git.notify = { notices.items.append(($0, $1)) }
        await git.setWorkspace(root)
        await git.showDiff()
        return (git, notices)
    }

    private func commit(_ id: String, _ git: GitController) async throws -> GitRevision {
        try #require(try await git.log(at: root).first { $0.id.hasPrefix(id) })
    }

    @Test("o grafo alterna entre todas as branches e só a atual")
    func scope() async throws {
        let (git, _) = await opened(SampleGit(files: Self.clean))
        #expect(try await git.log(at: root).contains { $0.id.hasPrefix("f3c7720") })
        git.screen.showsAllBranches = false
        #expect(try await !git.log(at: root).contains { $0.id.hasPrefix("f3c7720") })
    }

    @Test("a página do commit não lê o diff inteiro; o arquivo escolhido abre em outra aba com o diff dele")
    func page() async throws {
        let sample = SampleGit(files: Self.clean)
        let (git, _) = await opened(sample)
        let entry = try await commit("a4f91c2", git)
        await git.show(.revision(entry), at: root)
        #expect(!sample.commands.contains { $0[0] == "show" })
        #expect(git.diff == nil)
        let details = try await git.commitDetails(entry.commit, at: root)
        let file = try #require(details.files.first)
        await git.show(.revision(entry.showing(file)), at: root)
        #expect(git.diff?.isEmpty == false)
        #expect(git.openTabs.items.count == 2)
        #expect(sample.commands.last { $0[0] == "show" }?.last == file.path)
    }

    @Test("cherry-pick e reversão só rodam depois da confirmação e avisam")
    func confirmations() async throws {
        let sample = SampleGit(files: Self.clean)
        let (git, notices) = await opened(sample)
        let entry = try await commit("f3c7720", git)
        let pick = GitConfirmation(root: root, kind: .cherryPick(entry.commit))
        let revert = GitConfirmation(root: root, kind: .revert(entry.commit))
        #expect(!pick.isDestructive && !revert.isDestructive)
        #expect(sample.actions.isEmpty)
        await git.perform(pick)
        await git.perform(revert)
        #expect(sample.actions.map { $0[0] } == ["cherry-pick", "revert"])
        #expect(notices.items.map(\.tone) == [.good, .good])
    }

    @Test("com um agente na pasta, cherry-pick e reversão não rodam")
    func blocked() async throws {
        let sample = SampleGit(files: Self.clean)
        let (git, _) = await opened(sample)
        git.isCheckoutBusy = { _ in true }
        let entry = try await commit("f3c7720", git)
        await git.perform(GitConfirmation(root: root, kind: .cherryPick(entry.commit)))
        await git.perform(GitConfirmation(root: root, kind: .revert(entry.commit)))
        #expect(sample.actions.isEmpty)
        #expect(git.error != nil)
    }

    @Test("parar em conflito vira aviso para resolver, não um erro genérico")
    func stopsOnConflict() async throws {
        let sample = SampleGit { $0.failures["cherry-pick"] = "error: could not apply" }
        let (git, notices) = await opened(sample)
        let entry = try await commit("f3c7720", git)
        await git.perform(GitConfirmation(root: root, kind: .cherryPick(entry.commit)))
        #expect(git.error == nil)
        #expect(notices.items.last?.tone == .warning)

        let failing = SampleGit(files: Self.clean) { $0.failures["revert"] = "fatal" }
        let (other, _) = await opened(failing)
        await other.perform(GitConfirmation(root: root, kind: .revert(entry.commit)))
        #expect(other.error != nil)
    }
}
