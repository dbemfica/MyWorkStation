import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

@MainActor
@Suite("Fase 5: arquivos, código e Git na sessão")
struct SessionWorkspaceTests {
    let codex = ConnectorID("codex")
    let github = ConnectorID("github")

    struct Fixture {
        let sessions: SessionsController
        let runtime: FakeAgentRuntime
        let checkpoints: FakeCheckpointPort
        let git: FakeSessionGit
        let prs: FakePullRequests
        let operations: OperationsController
        let workspace: SessionWorkspaceController
        let id: SessionID
    }

    func make(caps: AgentRuntimeCapabilities = AgentRuntimeCapabilities(imageAttachments: true, textGeneration: true),
              directory: String? = "/repo") -> Fixture {
        let runtime = FakeAgentRuntime(providerID: codex)
        runtime.capabilities = caps
        let sessions = SessionsController(runtimeResolver: { $0 == runtime.providerID ? runtime : nil })
        let checkpoints = FakeCheckpointPort()
        sessions.checkpointPort = checkpoints
        let git = FakeSessionGit()
        let prs = FakePullRequests()
        let operations = OperationsController()
        let workspace = SessionWorkspaceController(sessions: sessions, git: git, checkpoints: checkpoints, operations: operations,
                                                   worktreeFolder: "/app/worktrees",
                                                   pullRequests: { kind in kind == .github ? (ConnectorID("github"), prs) : nil })
        let id = sessions.createSession(project: "P", workingDirectory: directory)
        sessions.setSelection(id, AgentSelection(providerID: codex, modelID: "gpt"))
        return Fixture(sessions: sessions, runtime: runtime, checkpoints: checkpoints, git: git, prs: prs,
                       operations: operations, workspace: workspace, id: id)
    }

    func turn(_ f: Fixture, _ text: String) async {
        let before = f.runtime.requests.count
        f.sessions.updateDraft(f.id, text)
        #expect(f.sessions.submit(f.id))
        await f.runtime.waitForRequests(before + 1)
        f.runtime.emit(.accepted(runID: RunID("r\(before + 1)"), providerSessionRef: "thread-1"))
        f.runtime.emit(.messageCompleted("ok"))
        f.runtime.emit(.completed)
        await f.sessions.waitUntilIdle(f.id)
    }

    func userMessages(_ f: Fixture) -> [Message] { f.sessions.session(f.id)!.messages.filter { $0.role == .user } }

    // MARK: Anexos

    @Test func imageAttachmentsGoWithTheTurnAndLeaveTheComposer() async {
        let f = make()
        let image = Attachment.image(path: "/tmp/print.png", name: "print.png", mediaType: "image/png", byteCount: 100)
        #expect(f.sessions.addAttachment(f.id, image) == nil)
        #expect(f.sessions.addAttachment(f.id, .pastedText("log grande")) == nil)
        await turn(f, "veja")
        #expect(f.runtime.requests.last?.attachments.map(\.name) == ["print.png", "Texto colado: log grande"])
        #expect(userMessages(f).last?.attachmentList.count == 2)
        #expect(f.sessions.session(f.id)!.draftAttachments.isEmpty)
    }

    @Test func attachmentsAloneCanBeSent() async {
        let f = make()
        _ = f.sessions.addAttachment(f.id, .image(path: "/tmp/a.png", name: "a.png", mediaType: "image/png", byteCount: 1))
        #expect(f.sessions.canSend(f.id))
    }

    @Test func imagesAreRefusedWhenTheAgentDoesNotTakeThem() async {
        let f = make(caps: AgentRuntimeCapabilities())
        let image = Attachment.image(path: "/tmp/a.png", name: "a.png", mediaType: "image/png", byteCount: 1)
        #expect(f.sessions.addAttachment(f.id, image) == .imagesUnsupported)
        #expect(f.sessions.addAttachment(f.id, .pastedText("texto")) == nil)
    }

    @Test func limitsAreAppliedWhenAdding() {
        let f = make()
        let heic = Attachment.image(path: "/tmp/a.heic", name: "a.heic", mediaType: "image/heic", byteCount: 1)
        #expect(f.sessions.addAttachment(f.id, heic) == .unsupportedImage)
        let id = f.sessions.session(f.id)!.id
        _ = f.sessions.addAttachment(id, .pastedText("x"))
        let item = f.sessions.session(id)!.draftAttachments[0]
        f.sessions.removeAttachment(id, item.id)
        #expect(f.sessions.session(id)!.draftAttachments.isEmpty)
    }

    @Test func queuedMessagesKeepTheirAttachments() async {
        let f = make(caps: AgentRuntimeCapabilities(queue: true, imageAttachments: true))
        f.sessions.updateDraft(f.id, "primeira")
        #expect(f.sessions.submit(f.id))
        await f.runtime.waitForRequests(1)
        f.runtime.emit(.accepted(runID: RunID("r1"), providerSessionRef: "thread-1"))
        _ = f.sessions.addAttachment(f.id, .pastedText("anexo da fila"))
        f.sessions.updateDraft(f.id, "segunda")
        #expect(f.sessions.submit(f.id))
        #expect(f.sessions.session(f.id)!.queuedMessages.first?.attachmentList.count == 1)
        f.runtime.emit(.completed)
        await f.runtime.waitForRequests(2)
        #expect(f.runtime.requests.last?.attachments.first?.text == "anexo da fila")
    }

    // MARK: Pontos de restauração

    @Test func eachTurnRecordsACheckpointBeforeAndAfter() async {
        let f = make()
        await turn(f, "mude o arquivo")
        let message = userMessages(f)[0]
        let checkpoint = try! #require(f.sessions.session(f.id)!.fileCheckpoint(for: message.id))
        #expect(checkpoint.before == "commit-1")
        #expect(checkpoint.after == "commit-2")
        #expect(checkpoint.directory == "/repo")
        let refs = f.checkpoints.refs
        #expect(refs.count == 2)
        #expect(refs[0].hasPrefix("refs/myworkstation/checkpoints/\(f.id.rawValue)/"))
        #expect(refs[0].hasSuffix("-antes") && refs[1].hasSuffix("-depois"))
    }

    @Test func noCheckpointWithoutAFolderOrOutsideGit() async {
        let f = make(directory: nil)
        await turn(f, "oi")
        #expect(f.sessions.session(f.id)!.fileCheckpoints.isEmpty)

        let g = make()
        g.checkpoints.isRepository = false
        await turn(g, "oi")
        #expect(g.sessions.session(g.id)!.fileCheckpoints.isEmpty)
        #expect(g.runtime.requests.count == 1)
    }

    @Test func checkpointFailureDoesNotBlockTheTurn() async {
        let f = make()
        f.checkpoints.failure = NormalizedError(code: "git", message: "falhou")
        await turn(f, "oi")
        #expect(f.runtime.requests.count == 1)
        #expect(f.sessions.session(f.id)!.fileCheckpoints.isEmpty)
    }

    @Test func turnSessionAndUncommittedChangesUseTheRightBases() async throws {
        let f = make()
        await turn(f, "primeira")
        await turn(f, "segunda")
        let second = userMessages(f)[1]
        f.checkpoints.patch = "diff --git a/a.txt b/a.txt\n--- a/a.txt\n+++ b/a.txt\n@@ -1 +1 @@\n-a\n+b"
        let files = try await f.workspace.changes(f.id, .turn(second.id))
        #expect(files.map(\.path) == ["a.txt"])
        #expect(f.checkpoints.diffs.last == .init(from: "commit-3", to: "commit-4"))
        _ = try await f.workspace.changes(f.id, .session)
        #expect(f.checkpoints.diffs.last == .init(from: "commit-1", to: nil))
        _ = try await f.workspace.changes(f.id, .uncommitted)
        #expect(f.checkpoints.uncommittedCalls == 1)
    }

    @Test func revertFilesRestoresTheCheckpointBeforeTheMessageAndKeepsABackup() async throws {
        let f = make()
        await turn(f, "primeira")
        await turn(f, "segunda")
        let second = userMessages(f)[1]
        #expect(f.workspace.canRevertFiles(f.id, toBefore: second.id))
        try await f.workspace.revertFiles(f.id, toBefore: second.id)
        #expect(f.checkpoints.restores.count == 1)
        #expect(f.checkpoints.restores[0].commit == "commit-3")
        #expect(f.checkpoints.restores[0].backupRef.hasPrefix("refs/myworkstation/backups/\(f.id.rawValue)/"))
        #expect(f.sessions.session(f.id)!.messages.last?.text.contains("Arquivos revertidos") == true)
    }

    @Test func revertIsNotOfferedWhileRunningOrWithoutCheckpoint() async {
        let f = make()
        #expect(!f.workspace.canRevertFiles(f.id, toBefore: UUID()))
        f.sessions.updateDraft(f.id, "oi")
        #expect(f.sessions.submit(f.id))
        await f.runtime.waitForRequests(1)
        let message = userMessages(f)[0]
        #expect(!f.workspace.canRevertFiles(f.id, toBefore: message.id))
        f.runtime.emit(.completed)
        await f.sessions.waitUntilIdle(f.id)
    }

    // MARK: Worktree

    @Test func newSessionInWorktreeCreatesTheBranchInTheAppFolder() async throws {
        let f = make()
        let id = try await f.workspace.createSessionInWorktree(from: "/repo/sub", project: "API", branch: "sessao/nova-tela")
        let s = try #require(f.sessions.session(id))
        #expect(f.git.added.count == 1)
        #expect(f.git.added[0].branch == "sessao/nova-tela")
        #expect(f.git.added[0].path.hasPrefix("/app/worktrees/repo-"))
        #expect(f.git.added[0].repository == "/repo")
        #expect(s.workingDirectory == f.git.added[0].path)
        #expect(s.worktree == SessionWorktree(path: f.git.added[0].path, branch: "sessao/nova-tela", repositoryRoot: "/repo"))
        #expect(s.project == "API")
    }

    @Test func invalidBranchNamesAreRejected() async {
        let f = make()
        await #expect(throws: NormalizedError.self) {
            _ = try await f.workspace.createSessionInWorktree(from: "/repo", project: "API", branch: "-x ruim")
        }
        #expect(f.git.added.isEmpty)
    }

    @Test func orphanWorktreesAreTheAppOnesNoSessionUses() async throws {
        let f = make()
        let id = try await f.workspace.createSessionInWorktree(from: "/repo", project: "API", branch: "sessao/a")
        let used = f.sessions.session(id)!.worktree!.path
        f.git.listed = [GitWorktree(path: "/repo", branch: "main"), GitWorktree(path: used, branch: "sessao/a"),
                        GitWorktree(path: "/app/worktrees/repo-velho", branch: "sessao/velho"),
                        GitWorktree(path: "/outro/lugar", branch: "x")]
        let orphans = await f.workspace.orphanWorktrees()
        #expect(orphans.map(\.worktree.path) == ["/app/worktrees/repo-velho"])
        try await f.workspace.removeWorktree(orphans[0])
        #expect(f.git.removed == ["/app/worktrees/repo-velho"])
    }

    @Test func busyCheckoutIsDetected() async {
        let f = make()
        #expect(!f.workspace.isCheckoutBusy("/repo"))
        f.sessions.updateDraft(f.id, "oi")
        #expect(f.sessions.submit(f.id))
        await f.runtime.waitForRequests(1)
        #expect(f.workspace.isCheckoutBusy("/repo"))
        #expect(!f.workspace.isCheckoutBusy("/outro"))
        f.runtime.emit(.completed)
        await f.sessions.waitUntilIdle(f.id)
    }

    // MARK: Commit, push e PR

    @Test func commitStagesEverythingWithTheMessage() async throws {
        let f = make()
        try await f.workspace.commit(f.id, message: "Ajusta a tela")
        #expect(f.git.commits == [.init(message: "Ajusta a tela", directory: "/repo")])
        await #expect(throws: NormalizedError.self) { try await f.workspace.commit(f.id, message: "  ") }
    }

    @Test func pushAsksForConfirmationWithTheDestination() async {
        let f = make()
        f.git.branch = "sessao/a"
        #expect(await f.workspace.requestPush(f.id))
        let pending = try! #require(f.operations.awaitingConfirmation)
        #expect(pending.kind == "session-push")
        #expect(pending.target == "origin · sessao/a")
        #expect(f.git.published.isEmpty)
        await f.operations.confirm()
        #expect(f.git.published == ["origin/sessao/a"])
    }

    @Test func pullRequestIsCreatedAfterConfirmationAndLinkedToTheSession() async throws {
        let f = make()
        f.git.branch = "sessao/a"
        f.git.remote = "git@github.com:acme/api.git"
        let target = try await f.workspace.pullRequestTarget(f.id)
        #expect(target.repository == "acme/api")
        #expect(target.connector == github)
        #expect(target.targetBranch == "main")
        #expect(f.workspace.requestPullRequest(f.id, target: target, title: "Nova tela", body: "Corpo", isDraft: false))
        #expect(f.operations.awaitingConfirmation?.target == "acme/api · sessao/a → main")
        #expect(f.prs.created.isEmpty)
        await f.operations.confirm()
        #expect(f.prs.created.map(\.title) == ["Nova tela"])
        let linked = try #require(f.sessions.session(f.id)!.linkedPullRequest)
        #expect(linked.pullRequest.number == 42)
        #expect(linked.connector == github)

        f.prs.current = PullRequest(number: 42, title: "Nova tela", repository: "acme/api", state: .merged, checks: .passing)
        await f.workspace.refreshLinkedPullRequest(f.id)
        #expect(f.sessions.session(f.id)!.linkedPullRequest?.pullRequest.state == .merged)
    }

    @Test func pullRequestWithoutAConnectedProviderExplains() async {
        let f = make()
        f.git.remote = "https://gitlab.com/acme/api.git"
        await #expect(throws: NormalizedError.self) { _ = try await f.workspace.pullRequestTarget(f.id) }
    }

    // MARK: Texto auxiliar

    @Test func commitMessageIsGeneratedByTheSessionAgentWithTheDiff() async throws {
        let f = make()
        f.checkpoints.patch = "diff --git a/a b/a\n+x"
        f.runtime.generatedText = "```\nAjusta o cálculo\n\nDetalhe\n```"
        let message = try await f.workspace.generate(.commitMessage, for: f.id)
        #expect(message == "Ajusta o cálculo\n\nDetalhe")
        let prompt = try #require(f.runtime.generationRequests.last)
        #expect(prompt.prompt.contains("diff --git a/a b/a"))
        #expect(prompt.selection.providerID == codex)
        #expect(prompt.workingDirectory == "/repo")
    }

    @Test func pullRequestTextIsSplitIntoTitleAndBody() async throws {
        let f = make()
        f.runtime.generatedText = "Título: Nova tela de login\n\nAdiciona a tela.\n- item"
        let text = try await f.workspace.generate(.pullRequest, for: f.id)
        let parsed = AuxiliaryText.pullRequest(from: text)
        #expect(parsed.title == "Nova tela de login")
        #expect(parsed.body == "Adiciona a tela.\n- item")
    }

    @Test func branchNamesAreSanitized() {
        #expect(AuxiliaryText.branchName(from: "Corrigir Ação de Login!!") == "sessao/corrigir-acao-de-login")
        #expect(AuxiliaryText.branchName(from: "`feature/Nova Tela`") == "sessao/feature-nova-tela")
        #expect(AuxiliaryText.branchName(from: "   ") == "sessao/nova-sessao")
        #expect(AuxiliaryText.branchName(from: String(repeating: "a", count: 90)).count <= 48)
        #expect(AuxiliaryText.isValidBranch("sessao/a-b"))
        #expect(!AuxiliaryText.isValidBranch("-x"))
        #expect(!AuxiliaryText.isValidBranch("a..b"))
        #expect(!AuxiliaryText.isValidBranch("a b"))
    }

    @Test func generationWithoutSupportExplains() async {
        let f = make(caps: AgentRuntimeCapabilities())
        await #expect(throws: NormalizedError.self) { _ = try await f.workspace.generate(.commitMessage, for: f.id) }
    }

    @Test func sessionTitleIsGeneratedAfterTheFirstTurnWhenEnabled() async {
        let f = make()
        f.workspace.generateSessionTitles = true
        f.runtime.generatedText = "\"Revisão do login\""
        await turn(f, "por favor revise o fluxo de login e diga o que falta")
        await f.workspace.waitForTitles()
        #expect(f.sessions.session(f.id)!.title == "Revisão do login")
        #expect(f.runtime.generationRequests.count == 1)
        await turn(f, "mais uma")
        await f.workspace.waitForTitles()
        #expect(f.runtime.generationRequests.count == 1)
    }

    @Test func titleStaysTheFirstLineWhenGenerationIsOff() async {
        let f = make()
        await turn(f, "primeira linha\nsegunda")
        await f.workspace.waitForTitles()
        #expect(f.sessions.session(f.id)!.title == "primeira linha")
        #expect(f.runtime.generationRequests.isEmpty)
    }
}
