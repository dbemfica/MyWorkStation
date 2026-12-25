import Testing
import Foundation
import Domain
import Adapters

/// Regras da tela do Git no controlador, com um repositório em memória.
@MainActor
@Suite("Git: painel")
struct GitPanelTests {
    private let root = SampleGit.root

    private func opened(_ sample: SampleGit) async -> (GitController, Notices) {
        let git = GitController(git: LocalGit(runner: sample))
        let notices = Notices()
        git.notify = { notices.items.append(($0, $1)) }
        await git.setWorkspace(root)
        await git.showDiff()
        return (git, notices)
    }

    private final class Notices { var items: [(text: String, tone: Tone)] = [] }

    private static let clean = SampleGit.files.filter { $0.state != "UU" }
    private static let onlyPending = SampleGit.files.filter { $0.state.first == "." }

    @Test("conflito bloqueia o commit e nenhum comando roda")
    func conflictBlocksCommit() async {
        let sample = SampleGit()
        let (git, notices) = await opened(sample)
        git.draft = "mensagem"
        await git.requestCommit()
        #expect(sample.actions.isEmpty)
        #expect(notices.items.last?.tone == .error)
        #expect(git.draft == "mensagem")
    }

    @Test("commit e push na mesma ação limpa a mensagem e avisa")
    func commitAndPush() async {
        let sample = SampleGit(files: Self.clean)
        let (git, notices) = await opened(sample)
        git.draft = "mensagem"
        await git.requestCommit(then: .push)
        #expect(sample.actions == [["commit", "-m", "mensagem"], ["push"]])
        #expect(git.draft.isEmpty)
        #expect(notices.items.last?.tone == .good)
    }

    @Test("se o push falhar, o commit já feito não volta à caixa e o erro aparece")
    func failedPushKeepsTheCommit() async {
        let sample = SampleGit(files: Self.clean) { $0.failures["push"] = "Could not resolve host" }
        let (git, _) = await opened(sample)
        git.draft = "mensagem"
        await git.requestCommit(then: .push)
        #expect(git.draft.isEmpty)
        #expect(git.error == LocalGitError.network.localizedDescription)
    }

    @Test("sem remota acompanhada, o push publica a branch")
    func pushPublishes() async {
        let sample = SampleGit(files: Self.clean) { $0.upstream = nil }
        let (git, _) = await opened(sample)
        git.draft = "m"
        await git.requestCommit(then: .push)
        let ref = "refs/heads/feat/git-source-control"
        #expect(sample.actions.last == ["push", "--set-upstream", "--", "origin", "\(ref):\(ref)"])
    }

    @Test("sem nada preparado, pergunta antes; confirmado, prepara tudo e faz commit")
    func asksBeforePreparingAll() async throws {
        let sample = SampleGit(files: Self.onlyPending)
        let (git, _) = await opened(sample)
        git.draft = "m"
        await git.requestCommit()
        #expect(sample.actions.isEmpty)
        let confirmation = try #require(git.screen.confirmation)
        await git.perform(confirmation)
        #expect(sample.actions.map { $0[0] } == ["add", "commit"])
        #expect(git.draft.isEmpty)
    }

    @Test("sem mensagem, a caixa pede o texto em vez de fazer commit")
    func missingMessage() async {
        let sample = SampleGit(files: Self.clean)
        let (git, _) = await opened(sample)
        await git.requestCommit()
        #expect(sample.actions.isEmpty)
        #expect(git.screen.isMessageMissing)
    }

    @Test("emendar sem mensagem mantém a anterior e sai do modo; com mensagem, troca")
    func amend() async {
        let sample = SampleGit(files: Self.clean)
        let (git, _) = await opened(sample)
        git.screen.setAmending(true, at: root)
        await git.requestCommit()
        #expect(sample.actions.last == ["commit", "--amend", "--no-edit"])
        #expect(!git.screen.isAmending(root))
        git.screen.setAmending(true, at: root)
        git.draft = "outra"
        await git.requestCommit()
        #expect(sample.actions.last == ["commit", "--amend", "-m", "outra"])
        #expect(git.draft.isEmpty)
    }

    @Test("desfazer o commit devolve a mensagem sem apagar um texto já digitado")
    func undoReturnsTheMessage() async {
        let sample = SampleGit(files: Self.clean)
        let (git, _) = await opened(sample)
        await git.perform(GitConfirmation(root: root, kind: .undoCommit))
        #expect(sample.actions == [["reset", "--soft", "HEAD^"]])
        #expect(git.draft == "feat(git): adiciona painel de controle de código-fonte")
        git.draft = "em andamento"
        await git.perform(GitConfirmation(root: root, kind: .undoCommit))
        #expect(git.draft == "em andamento")
    }

    @Test("com um agente trabalhando na pasta, nada que mexe nos arquivos roda")
    func busyCheckoutIsProtected() async throws {
        let sample = SampleGit(files: Self.clean)
        let (git, _) = await opened(sample)
        git.isCheckoutBusy = { _ in true }
        let stash = GitStash(id: "stash@{0}", commit: "aaa1", message: "m")
        await git.updateRemote(.pull, at: root)
        await git.synchronize(root)
        await git.updateStash(.save("", includeUntracked: false), at: root)
        await git.updateStash(.apply(stash, remove: true), at: root)
        await git.perform(GitConfirmation(root: root, kind: .discard(git.statuses[root]!.changes)))
        await git.updateReference(.createAndSwitch("nova"), at: root)
        git.draft = "m"
        await git.requestCommit(then: .synchronize)
        #expect(sample.actions.isEmpty)
        #expect(git.error != nil)
        await git.updateRemote(.push, at: root)
        #expect(sample.actions == [["push"]])
    }

    @Test("descartar passa só alterações do disco, mesmo pedindo tudo")
    func discardAll() async {
        let sample = SampleGit(files: Self.clean)
        let (git, _) = await opened(sample)
        await git.perform(GitConfirmation(root: root, kind: .discard(git.statuses[root]!.changes.filter { $0.group == .pending })))
        #expect(sample.actions.map { $0[0] } == ["restore", "clean"])
        #expect(git.statuses[root]?.changes.allSatisfy { $0.group == .staged } == true)
    }

    @Test("a confirmação de descarte avisa quando há arquivo que será apagado")
    func discardTexts() {
        let tracked = GitChange(path: "a/x.swift", group: .pending, code: "M")
        let new = GitChange(path: "b.swift", group: .pending, code: "?")
        let one = GitConfirmation(root: root, kind: .discard([tracked]))
        #expect(one.title == "Descartar alterações em x.swift?")
        #expect(!one.message.contains("apagado"))
        #expect(GitConfirmation(root: root, kind: .discard([new])).message.contains("será apagado do disco"))
        #expect(GitConfirmation(root: root, kind: .discard([tracked, new])).title == "Descartar 2 alterações?")
        #expect(one.isDestructive)
        #expect(!GitConfirmation(root: root, kind: .prepareAndCommit([tracked], then: .none)).isDestructive)
    }

    @Test("fora da tela do Git, totais e stashes não são consultados")
    func detailsOnlyWithTheScreenOpen() async {
        let sample = SampleGit()
        let git = GitController(git: LocalGit(runner: sample))
        await git.setWorkspace(root)
        await git.refresh(quietly: true)
        #expect(!sample.commands.contains { $0.contains("--numstat") || $0[0] == "stash" })
        await git.showDiff()
        #expect(git.details[root]?.stashes.count == 2)
        #expect(git.details[root]?.totals.isEmpty == false)
        git.hideDiff()
        let before = sample.commands.count
        await git.refresh(quietly: true)
        #expect(!sample.commands.dropFirst(before).contains { $0.contains("--numstat") })
    }

    @Test("com o status igual, a consulta periódica relê só os totais e não avisa a tela")
    func quietRefreshIsCheap() async {
        let sample = SampleGit()
        let (git, _) = await opened(sample)
        let before = sample.commands.count
        let details = git.details[root]
        await git.refresh(quietly: true)
        #expect(!sample.commands.dropFirst(before).contains { $0[0] == "stash" || $0[0] == "log" })
        #expect(git.details[root] == details)
    }

    @Test("atualizar busca no remoto; sem remotos, só relê")
    func fetchNeedsARemote() async {
        let sample = SampleGit()
        let (git, _) = await opened(sample)
        await git.fetch(root)
        #expect(sample.actions == [["fetch"]])
        sample.update { $0.remotes = []; $0.commands = [] }
        await git.fetch(root)
        #expect(sample.actions.isEmpty)
        #expect(git.error == nil)
    }

    @Test("trocar para uma remota usa a branch local de mesmo nome, se já existir")
    func remoteSwitch() async {
        let sample = SampleGit(files: Self.clean)
        let (git, _) = await opened(sample)
        let refs = (try? await git.references(at: root)) ?? []
        await git.checkout(GitReference(name: "origin/main", kind: .remote), among: refs, at: root)
        await git.checkout(GitReference(name: "origin/feat/teams-connector", kind: .remote), among: refs, at: root)
        #expect(sample.actions == [["switch", "--", "main"], ["switch", "--track", "refs/remotes/origin/feat/teams-connector"]])
    }

    @Test("o trilho sabe quando algum repositório tem conflito")
    func railConflict() async {
        let (conflicted, _) = await opened(SampleGit())
        #expect(conflicted.hasConflicts)
        #expect(conflicted.count == 8)
        let (clean, _) = await opened(SampleGit(files: Self.clean))
        #expect(!clean.hasConflicts)
    }

    @Test("o filtro de conflitos volta a Todos quando o último é resolvido")
    func filterFallsBack() {
        let screen = GitScreenModel()
        screen.filter = .conflict
        let change = GitChange(path: "a", group: .conflict, code: "U")
        #expect(screen.activeFilter(in: GitStatus(branch: "main", changes: [change])) == .conflict)
        #expect(screen.activeFilter(in: GitStatus(branch: "main", changes: [])) == .all)
    }

    @Test("a largura da barra fica entre 240 e 480")
    func sidebarWidth() {
        let screen = GitScreenModel()
        screen.sidebarWidth = 100
        #expect(screen.sidebarWidth == Size.scmSidebarMinWidth)
        screen.sidebarWidth = 900
        #expect(screen.sidebarWidth == Size.scmSidebarMaxWidth)
    }
}
