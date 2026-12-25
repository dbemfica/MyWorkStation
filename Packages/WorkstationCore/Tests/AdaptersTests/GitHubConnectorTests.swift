import Foundation
import Testing
import Domain
import Application
@testable import Adapters

@Suite("Conector GitHub (gh simulado)")
struct GitHubConnectorTests {
    final class Terminal: @unchecked Sendable { var commands: [[String]] = [] }

    func make(found: Bool = true, version: String = "gh version 2.92.0 (2026-04-28)", auth: String = "auth-status-ok")
        -> (GitHubConnector, RecordingCommandRunner, Terminal) {
        let runner = RecordingCommandRunner()
        runner.on(["--version"], stdout: version + "\n")
        runner.on(["auth", "status", "--json", "hosts", "--hostname", "github.com"], fixture: auth)
        let terminal = Terminal()
        let connector = GitHubConnector(
            locator: ExecutableLocator(isExecutable: { found && $0 == "/opt/homebrew/bin/gh" }, loginShellPath: { nil }, processPath: "", home: "/x"),
            runnerFactory: { _ in runner },
            openTerminal: { terminal.commands.append($0) })
        return (connector, runner, terminal)
    }

    @Test func missingTool() async {
        #expect(await make(found: false).0.checkPrerequisites() == .toolMissing(tool: "gh"))
    }

    @Test func oldVersionIsIncompatible() async {
        guard case .incompatibleVersion = await make(version: "gh version 2.10.0").0.checkPrerequisites() else { Issue.record("esperava incompatível"); return }
    }

    @Test func readySessionShowsAccountWithoutRequestingToken() async {
        let (c, runner, _) = make()
        guard case .ready(let d) = await c.currentState() else { Issue.record("esperava pronto"); return }
        #expect(d.account == "pessoa-teste")
        #expect(d.host == "github.com")
        #expect(!runner.calls.joined().contains("--show-token"))
        #expect(!runner.calls.joined().contains("-t"))
    }

    @Test func noSessionRequiresLoginAndInvalidSessionExpired() async {
        #expect(await make(auth: "auth-status-none").0.currentState() == .loginRequired)
        #expect(await make(auth: "auth-status-invalid").0.currentState() == .sessionExpired)
    }

    @Test func connectOpensOfficialWebLoginInTerminal() async {
        let (c, _, terminal) = make(auth: "auth-status-none")
        let state = await c.connect()
        #expect(state == .loginRequired)
        #expect(terminal.commands == [["/opt/homebrew/bin/gh", "auth", "login", "--web", "--hostname", "github.com", "--git-protocol", "https"]])
    }

    @Test func invalidHostIsRejectedBeforeAnyCommand() async {
        let (c, _, terminal) = make()
        await c.apply(configuration: ["host": "github.com; rm -rf ~"])
        guard case .error(let e) = await c.connect() else { Issue.record("esperava erro"); return }
        #expect(e.code == "invalid-host")
        #expect(terminal.commands.isEmpty)
    }

    @Test func listsRepositories() async throws {
        let (c, runner, _) = make()
        runner.on(["repo", "list", "--limit", "100", "--json", "nameWithOwner,name,description,isPrivate,defaultBranchRef,url,updatedAt"], fixture: "repo-list")
        let repos = try await c.listRepositories()
        #expect(repos.map(\.scope) == ["exemplo/app", "exemplo/docs"])
        #expect(repos[0].defaultBranch == "main")
        #expect(repos[0].isPrivate)
        #expect(repos[1].detail == nil)
    }

    @Test func pullRequestsAcrossReposAndPerRepoWithChecksAndReview() async throws {
        let (c, runner, _) = make()
        runner.on(["search", "prs", "--involves", "@me", "--state", "open", "--limit", "50", "--json", "number,title,repository,author,isDraft,state,updatedAt,url"], fixture: "search-prs-involves")
        runner.on(["pr", "list", "-R", "exemplo/app", "--state", "open", "--limit", "50", "--json",
                   "number,title,author,headRefName,baseRefName,isDraft,state,reviewDecision,statusCheckRollup,updatedAt,url"], fixture: "pr-list-repo")
        let mine = try await c.listPullRequests(repository: nil)
        #expect(mine.map(\.id) == ["exemplo/app#12", "exemplo/docs#3"])
        #expect(mine[1].state == .draft)
        let repo = try await c.listPullRequests(repository: "exemplo/app")
        #expect(repo[0].checks == .failing)
        #expect(repo[0].review == .reviewRequired)
        #expect(repo[0].sourceBranch == "fix/login")
        #expect(repo[1].checks == .pending)
        #expect(repo[1].review == .approved)
    }

    @Test func writeCommandsPassUserTextAsSeparateArguments() async throws {
        let (c, runner, _) = make()
        let title = "Corrige \"login\"; $(whoami)"
        runner.on(["pr", "create", "-R", "exemplo/app", "--base", "main", "--head", "fix/login", "--title", title, "--body", "Corpo"],
                  stdout: "https://github.com/exemplo/app/pull/13\n")
        let pr = try await c.createPullRequest(PullRequestDraft(repository: "exemplo/app", title: title, body: "Corpo",
                                                                sourceBranch: "fix/login", targetBranch: "main"))
        #expect(pr.number == 13)

        let target = PullRequest(number: 12, title: "x", repository: "exemplo/app")
        runner.on(["pr", "review", "12", "-R", "exemplo/app", "--approve", "--body", "ok"])
        try await c.review(target, action: .approve, body: "ok")
        runner.on(["pr", "merge", "12", "-R", "exemplo/app", "--squash"])
        try await c.merge(target, method: .squash)
        #expect(runner.called(["pr", "merge"]) == ["pr", "merge", "12", "-R", "exemplo/app", "--squash"])
    }

    @Test func issuesAssignedCreateCloseReopenEdit() async throws {
        let (c, runner, _) = make()
        runner.on(["search", "issues", "--assignee", "@me", "--state", "open", "--limit", "50", "--json", "number,title,repository,state,labels,updatedAt,url"], fixture: "search-issues-assigned")
        let items = try await c.listAssigned()
        #expect(items.first?.id == "exemplo/app#40")
        #expect(items.first?.labels == ["bug"])
        let item = try #require(items.first)
        runner.on(["issue", "close", "40", "-R", "exemplo/app"])
        #expect(try await c.change(item, .close).isOpen == false)
        runner.on(["issue", "reopen", "40", "-R", "exemplo/app"])
        #expect(try await c.change(item, .reopen).isOpen)
        runner.on(["issue", "edit", "40", "-R", "exemplo/app", "--title", "Novo", "--body", "B"])
        #expect(try await c.change(item, .edit(title: "Novo", body: "B")).title == "Novo")
        runner.on(["issue", "create", "-R", "exemplo/app", "--title", "T", "--body", "B"], stdout: "https://github.com/exemplo/app/issues/41\n")
        #expect(try await c.createWorkItem(WorkItemDraft(scope: "exemplo/app", title: "T", body: "B")).number == 41)
        #expect(try await c.states(scope: "exemplo/app", kind: "Issue") == ["open", "closed"])
    }

    @Test func actionsRunsWorkflowsDispatchOnlyWhenSupported() async throws {
        let (c, runner, _) = make()
        runner.on(["run", "list", "-R", "exemplo/app", "--limit", "30", "--json",
                   "databaseId,displayTitle,workflowName,status,conclusion,headBranch,event,createdAt,url"], fixture: "run-list")
        let runs = try await c.listRuns(scope: "exemplo/app")
        #expect(runs.map(\.status) == [.failed, .running, .succeeded])
        runner.on(["workflow", "list", "-R", "exemplo/app", "--all", "--json", "id,name,path,state"], fixture: "workflow-list")
        runner.on(["workflow", "view", "1", "-R", "exemplo/app", "--yaml"], stdout: "on:\n  push:\n  pull_request:\n")
        runner.on(["workflow", "view", "2", "-R", "exemplo/app", "--yaml"], stdout: "on:\n  workflow_dispatch:\n    inputs: {}\n")
        let pipelines = try await c.listPipelines(scope: "exemplo/app")
        #expect(pipelines.map(\.name) == ["CI", "Deploy"])
        #expect(pipelines.map(\.canDispatch) == [false, true])

        await #expect(throws: WorkError.self) { try await c.dispatch(pipelines[0], ref: "main") }
        runner.on(["workflow", "run", "2", "-R", "exemplo/app", "--ref", "main"])
        try await c.dispatch(pipelines[1], ref: "main")
        runner.on(["run", "cancel", "901", "-R", "exemplo/app"])
        try await c.cancel(runs[1])
        runner.on(["run", "rerun", "900", "-R", "exemplo/app", "--failed"])
        try await c.rerun(runs[0])
        runner.on(["run", "view", "900", "-R", "exemplo/app", "--log-failed"], stdout: "build\tFalhou: token=abc123\n")
        #expect(try await c.log(runs[0]) == "build\tFalhou: token=[oculto]\n")
    }

    @Test func inboxCombinesAssignedIssuesAndReviewRequests() async throws {
        let (c, runner, _) = make()
        runner.on(["search", "issues", "--assignee", "@me", "--state", "open", "--limit", "50", "--json", "number,title,repository,state,labels,updatedAt,url"], fixture: "search-issues-assigned")
        runner.on(["search", "prs", "--review-requested", "@me", "--state", "open", "--limit", "50", "--json", "number,title,repository,updatedAt,url"], fixture: "search-prs-review")
        let items = try await c.inboxItems()
        #expect(Set(items.map(\.kind)) == [.assignment, .reviewRequest])
        #expect(items.contains { $0.id == "github:review:exemplo/app#12" && $0.detail.contains("Revisão solicitada") })
    }

    @Test func permissionAndSessionErrorsAreNormalized() async {
        let (c, runner, _) = make()
        runner.on(["issue", "close", "40", "-R", "exemplo/app"], stderr: "GraphQL: Resource not accessible by integration (closeIssue)", exit: 1)
        let item = WorkItem(number: 40, title: "x", scope: "exemplo/app", state: "open", isOpen: true)
        await #expect(throws: WorkError.notPermitted("Sem permissão para esta ação em exemplo/app.")) { try await c.change(item, .close) }
    }

    @Test func descriptorContributesOneRailEntry() {
        guard case .contributions(let items) = make().0.descriptor.navigation else { Issue.record("sem contribuições"); return }
        #expect(items.map(\.title) == ["GitHub"])
    }
}

@Suite("Descritor do GitHub no trilho")
struct GitHubRailIconTests {
    @Test func railUsesOfficialGitHubMark() {
        let contribution = ConnectorDescriptors.gitHub.navigation.contributions.first { $0.id == "github.main" }
        #expect(contribution?.brandMark == "GitHubMark")
    }
}
