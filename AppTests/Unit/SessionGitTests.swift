import Foundation
import Testing
import Domain
import Application

@MainActor
@Suite("Do card da sessão para o Git")
struct SessionGitTests {
    private let edited = WorktreeGit.worktree + "/Login.swift"

    private func make(_ sessions: [AgentSession], git: WorktreeGit = WorktreeGit()) async -> AppModel {
        // Prepara o `NSApp` sem mostrar nada.
        _ = await TestModel.make()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mw-unit-\(UUID().uuidString)")
        let model = AppModel(options: LaunchOptions(uiTesting: true, simulated: true, storeDirectory: folder, git: git.port))
        model.sessions.restore(sessions: sessions, selected: sessions[0].id, favorites: [], projects: [])
        return model
    }

    @Test("acha a worktree que o agente usou, com branch e arquivos modificados")
    func locatesAgentWorktree() async throws {
        let model = await make([WorktreeGit.session(edited: [WorktreeGit.root + "/README.md", edited])])
        let found = try #require(try await model.locateGit(of: model.sessions.sessions[0].id))
        #expect(found.root == WorktreeGit.worktree)
        #expect(found.isWorktree)
        #expect(found.status.branch == "login" && found.status.changedPathCount == 2)
    }

    @Test("sem edição do agente, vale a pasta da sessão")
    func locatesSessionFolder() async throws {
        let model = await make([WorktreeGit.session()])
        let found = try #require(try await model.locateGit(of: model.sessions.sessions[0].id))
        #expect(found.root == WorktreeGit.root && !found.isWorktree)
        #expect(found.status.changedPathCount == 1)
    }

    @Test("worktree criada pelo app vale sem edição; se sumiu do disco, cai no repositório")
    func locatesAppWorktree() async throws {
        var session = WorktreeGit.session(folder: WorktreeGit.worktree)
        session.worktree = SessionWorktree(path: WorktreeGit.worktree, branch: "login", repositoryRoot: WorktreeGit.root)
        for (git, root) in [(WorktreeGit(), WorktreeGit.worktree), (WorktreeGit(missing: [WorktreeGit.worktree]), WorktreeGit.root)] {
            let model = await make([session], git: git)
            #expect(try await model.locateGit(of: session.id)?.root == root)
        }
    }

    @Test("Ver no Git abre a worktree no projeto, sem trocar a sessão, e mantém o repositório principal na lista")
    func opensWorktree() async {
        let sessions = [WorktreeGit.session("Aberta", folder: nil), WorktreeGit.session("Outra", edited: [edited])]
        let model = await make(sessions)
        model.workspaceSheet = .details(sessions[1].id)
        model.git.screen.query = "antiga"
        await model.openGit(for: sessions[1].id)
        #expect(model.workspaceSheet == nil)
        #expect(model.connectors.destination == .git)
        #expect(model.git.repository == WorktreeGit.worktree)
        #expect(model.git.projectDirectory == WorktreeGit.root)
        #expect(model.git.roots == [WorktreeGit.root, WorktreeGit.worktree])
        #expect(model.git.screen.query.isEmpty)
        #expect(model.sessions.selectedSessionID == sessions[0].id)
    }

    @Test("abrir de novo volta à pasta da sessão, mesmo com outro repositório em exibição")
    func reopens() async {
        let sessions = [WorktreeGit.session("Raiz"), WorktreeGit.session("Worktree", edited: [edited])]
        let model = await make(sessions)
        await model.openGit(for: sessions[1].id)
        await model.openGit(for: sessions[0].id)
        #expect(model.git.repository == WorktreeGit.root)
    }

    @Test("de dois pedidos seguidos, vale o último")
    func lastRequestWins() async {
        let sessions = [WorktreeGit.session("Raiz"), WorktreeGit.session("Worktree", edited: [edited])]
        let model = await make(sessions)
        // `async let` não garante a ordem de início: o primeiro pedido começa aqui e segue em andamento durante o segundo.
        let first = Task.immediate { await model.openGit(for: sessions[0].id) }
        await model.openGit(for: sessions[1].id)
        await first.value
        #expect(model.git.repository == WorktreeGit.worktree)
    }

    @Test("sem pasta, não navega; fora de um repositório, o Git explica")
    func withoutRepository() async throws {
        let sessions = [WorktreeGit.session(folder: nil), WorktreeGit.session(folder: "/Outro")]
        let model = await make(sessions)
        let before = model.connectors.destination
        #expect(!model.canOpenGit(sessions[0]) && model.canOpenGit(sessions[1]))
        await model.openGit(for: sessions[0].id)
        #expect(model.connectors.destination == before)
        #expect(try await model.locateGit(of: sessions[1].id) == nil)
        await model.openGit(for: sessions[1].id)
        #expect(model.connectors.destination == .git)
        #expect(model.git.repository == nil && model.git.error != nil)
    }

    @Test("os detalhes trazem o resumo, o Git e as mudanças da sessão")
    func loadsDetails() async {
        var session = WorktreeGit.session(edited: [edited])
        session.messages = [Message(role: .user, text: "acme/loja#12")]
        session.recordCheckpoint(FileCheckpoint(messageID: session.messages[0].id, directory: WorktreeGit.root, before: "a"))
        let model = await make([session])
        let loader = SessionDetailsLoader()
        await loader.load(session.id, from: model)
        #expect(loader.details?.userReferences.map(\.number) == [12])
        guard case .ready(let location) = loader.git else { Issue.record("Git não carregou: \(loader.git)"); return }
        #expect(location.root == WorktreeGit.worktree)
        #expect(loader.changes == SessionDetailsLoader.Changes(files: 2, additions: 2, deletions: 1))
    }

    @Test("sem pasta, sem repositório ou com falha do Git, o restante dos detalhes continua")
    func detailsWithoutGit() async {
        let sessions = [WorktreeGit.session(folder: nil), WorktreeGit.session(folder: "/Outro")]
        let model = await make(sessions)
        let loader = SessionDetailsLoader()
        await loader.load(sessions[0].id, from: model)
        #expect(loader.git == .noFolder && loader.details != nil && loader.changes == nil)
        await loader.load(sessions[1].id, from: model)
        #expect(loader.git == .noRepository && loader.details != nil)
        let broken = await make([sessions[0], WorktreeGit.session()], git: WorktreeGit(missing: [WorktreeGit.root]))
        await loader.load(broken.sessions.sessions[1].id, from: broken)
        #expect(loader.git == .noRepository && loader.details != nil)
    }
}
