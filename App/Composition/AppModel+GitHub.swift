import Foundation
import Domain
import Application
import Adapters

/// Resultado de pedir "Implementar" numa issue.
enum ImplementationStart: Equatable {
    case opened(SessionID)
    /// Vários projetos locais são deste repositório.
    case chooseProject([LocalProject])
    /// Nenhum projeto local é deste repositório.
    case needsFolder
    case failed
}

/// Área do GitHub: sessões ligadas a issues e gravações, sempre com confirmação.
extension AppModel {
    static let gitHubID = ConnectorID("github")

    static func makeGitHub(composition: AppComposition, repository: String?) -> RepositoryWorkController {
        let controller = RepositoryWorkController(
            work: { composition.port(gitHubID, (any RepositoryWorkPort).self) },
            repositories: { composition.port(gitHubID, (any RepositoriesPort).self) },
            describe: WorkErrorText.describe)
        controller.restore(repository: repository)
        return controller
    }

    /// Dados de uma conta não ficam na memória depois de desconectar nem aparecem em outra conta.
    func gitHubStateChanged(_ state: ConnectionState) {
        let account: String?
        switch state {
        case .ready(let details): account = "\(details.account ?? "")@\(details.host ?? "")"
        case .offline, .checking: return
        default: account = nil
        }
        gitHub.use(account: account)
        references.use(account: account)
    }

    var isGitHubDestination: Bool { connectors.destination == .contributed(connector: Self.gitHubID, contribution: "github.main") }

    var isGitHubOffline: Bool { if case .offline = connectors.states[Self.gitHubID] { true } else { false } }

    /// Repositórios para seletores, incluindo o atual quando ele é de uma organização e não vem na lista.
    var gitHubRepositories: [Repository] {
        guard let current = gitHub.repository, !gitHub.repositories.contains(where: { $0.scope == current }) else { return gitHub.repositories }
        return [Repository(scope: current, name: current.split(separator: "/").last.map(String.init) ?? current)] + gitHub.repositories
    }

    // MARK: Sessões ligadas

    /// Sessões não arquivadas ligadas a issues do repositório aberto.
    var gitHubSessions: [AgentSession] {
        guard let repository = gitHub.repository else { return [] }
        return sessions.infos.filter { $0.archivedAt == nil && $0.linkedIssue.map { Self.isLink($0, to: repository) } == true }
    }

    var issuesInSession: Set<Int> { Set(gitHubSessions.compactMap { $0.linkedIssue?.number }) }

    func session(for issue: RepositoryIssue) -> SessionID? {
        sessions.infos.first { info in
            info.archivedAt == nil && info.linkedIssue.map { $0.number == issue.number && Self.isLink($0, to: issue.repository) } == true
        }?.id
    }

    private static func isLink(_ link: LinkedIssue, to repository: String) -> Bool {
        link.connector == gitHubID && link.repository.lowercased() == repository.lowercased()
    }

    /// Abre a sessão da issue ou cria uma com o prompt em rascunho. Nada é enviado ao agente.
    func implementIssue(_ issue: RepositoryIssue) async -> ImplementationStart {
        if let id = session(for: issue) { openSession(id); return .opened(id) }
        var matches: [LocalProject] = []
        for project in sessions.projects {
            let remote = await workspace.remoteRepository(at: project.workingDirectory)
            if remote?.kind == .github, remote?.scope.lowercased() == issue.repository.lowercased() { matches.append(project) }
        }
        switch matches.count {
        case 0: return .needsFolder
        case 1: return await implementIssue(issue, in: matches[0])
        default: return .chooseProject(matches)
        }
    }

    /// Usa a pasta escolhida, criando o projeto se ainda não houver um para ela.
    func implementIssue(_ issue: RepositoryIssue, folder: URL) async -> ImplementationStart {
        let path = folder.standardizedFileURL.path
        if let remote = await workspace.remoteRepository(at: path), remote.scope.lowercased() != issue.repository.lowercased() {
            showToast(AppText("app.theChosenFolderBelongsToThe", "A pasta escolhida é do repositório \(remote.scope), não de \(issue.repository).", remote.scope, issue.repository))
            return .failed
        }
        let project = sessions.projects.first { $0.workingDirectory == path } ?? sessions.createProject(directory: folder)
        return await implementIssue(issue, in: project)
    }

    func implementIssue(_ issue: RepositoryIssue, in project: LocalProject) async -> ImplementationStart {
        let full: RepositoryIssue
        do { full = try await gitHub.fullIssue(issue) }
        catch { showToast(WorkErrorText.describe(error)); return .failed }
        // Um segundo clique durante a leitura não cria outra sessão.
        if let id = session(for: issue) { openSession(id); return .opened(id) }
        guard let id = sessions.createSession(in: project.id) else { return .failed }
        sessions.rename(id, title: "Implementar #\(issue.number)")
        sessions.setLinkedIssue(id, LinkedIssue(connector: Self.gitHubID, repository: issue.repository, number: issue.number, title: full.title))
        sessions.updateDraft(id, IssuePrompt.text(for: full))
        openSession(id)
        focusComposerToken += 1
        return .opened(id)
    }

    // MARK: Gravações

    func requestIssueCreation() {
        guard let draft = gitHub.draft, let port = composition.port(Self.gitHubID, (any RepositoryWorkPort).self) else { return }
        let start = Date().addingTimeInterval(-60)
        let labels = draft.labels.isEmpty ? nil : AppText("app.issueLabels", "Labels: \(draft.labels.joined(separator: ", "))", draft.labels.joined(separator: ", "))
        requestWork("create-issue", AppText("app.createIssue", "Criar issue"), target: draft.repository, on: Self.gitHubID, detail: .joined([.verbatim("“\(draft.title)”"), labels], separator: "\n"),
                    reconcile: { [gitHub] in
                        let listing = try? await port.listIssues(repository: draft.repository)
                        let found = listing?.issues.contains { $0.title == draft.title && ($0.createdAt ?? .distantPast) >= start } ?? false
                        if found { gitHub.finishCreation() }
                        return found
                    }) { [gitHub] in
            _ = try await port.createIssue(draft)
            // Se o usuário mudou o rascunho durante o envio, o texto novo fica.
            if gitHub.draft == draft { gitHub.finishCreation() }
        }
    }

    func requestIssueUpdate() {
        guard let base = gitHub.editBase, let edit = gitHub.edit,
              let port = composition.port(Self.gitHubID, (any RepositoryWorkPort).self) else { return }
        requestWork("edit-issue", AppText("app.editIssueNumber", "Editar issue #\(base.number)", "\(base.number)"), target: base.id, on: Self.gitHubID, detail: .verbatim("“\(edit.title)”")) { [gitHub] in
            do {
                try await port.updateIssue(base, edit)
                if gitHub.edit == edit { gitHub.cancelEdit() }
            } catch WorkError.conflict {
                if gitHub.editBase?.id == base.id { gitHub.hasConflict = true }
                throw WorkError.conflict
            }
        }
    }

    /// Fecha a issue aberta ou reabre a fechada.
    func requestIssueState(_ issue: RepositoryIssue) {
        guard let port = composition.port(Self.gitHubID, (any WorkItemsPort).self) else { return }
        requestWork(issue.isOpen ? "close" : "reopen", issue.isOpen ? AppText("app.closeIssue", "Fechar issue #\(issue.number)", "\(issue.number)")
                    : AppText("app.reopenIssue", "Reabrir issue #\(issue.number)", "\(issue.number)"), target: issue.id,
                    on: Self.gitHubID, detail: .verbatim("“\(issue.title)”")) {
            _ = try await port.change(issue.workItem, issue.isOpen ? .close : .reopen)
        }
    }

    func requestIssueDeletion(_ issue: RepositoryIssue) {
        guard let port = composition.port(Self.gitHubID, (any RepositoryWorkPort).self) else { return }
        requestWork("delete-issue", AppText("app.deleteIssueNumber", "Excluir issue #\(issue.number)", "\(issue.number)"), target: issue.id, on: Self.gitHubID,
                    detail: AppText("app.deletesTitleAndItsCommentsFrom", "Exclui “\(issue.title)” e os comentários do GitHub. Não é possível desfazer.", issue.title), destructive: true) { [gitHub] in
            try await port.deleteIssue(repository: issue.repository, number: issue.number)
            if gitHub.page == .issue(issue.number) { gitHub.open(.issues) }
        }
    }

    func requestReview(_ pr: PullRequest, _ action: ReviewAction, comment: String = "", on connector: ConnectorID, onPublished: @escaping @MainActor @Sendable () -> Void = {}) {
        guard let port = composition.port(connector, (any PullRequestsPort).self) else { return }
        let text = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = !text.isEmpty ? text : action == .approve ? "" : "Revisado no My Workstation."
        requestWork("review-\(action.rawValue)", AppText("app.reviewPR", "\(action.label) PR #\(pr.number)", action.label, "\(pr.number)"), target: pr.id, on: connector,
                    detail: .joined([AppText("app.publishesAReviewInRepositoryWith", "Publica uma revisão em \(pr.repository) com a sua conta.", pr.repository), .verbatim(text.isEmpty ? "" : "“\(text)”")], separator: "\n")) {
            try await port.review(pr, action: action, body: body)
            onPublished()
        }
    }

    func requestMerge(_ pr: PullRequest, _ method: MergeMethod, on connector: ConnectorID) {
        guard let port = composition.port(connector, (any PullRequestsPort).self) else { return }
        requestWork("merge", AppText("app.mergePrNumber", "Mesclar PR #\(pr.number)", "\(pr.number)"), target: pr.id, on: connector,
                    detail: AppText("app.mergeDetail", "Mescla \(pr.sourceBranch ?? "a branch") em \(pr.targetBranch ?? "destino") usando \(method.label.lowercased()). Esta ação não pode ser desfeita no app.", pr.sourceBranch.map { .verbatim($0) } ?? AppText("app.theBranch", "a branch"), pr.targetBranch.map { .verbatim($0) } ?? AppText("app.theTarget", "destino"), method.label.lowercased()),
                    destructive: true,
                    reconcile: { (try? await port.pullRequest(repository: pr.repository, number: pr.number))??.state == .merged }) {
            try await port.merge(pr, method: method)
        }
    }

    /// Apresenta a confirmação. Se o resultado anterior da mesma operação é desconhecido, consulta o serviço antes.
    private func requestWork(_ kind: String, _ title: AppText, target: String, on connector: ConnectorID, detail: AppText? = nil,
                             destructive: Bool = false, reconcile: (@MainActor @Sendable () async -> Bool)? = nil,
                             _ perform: @escaping @MainActor @Sendable () async throws -> Void) {
        let request = OperationRequest(kind: kind, title: title, target: target, account: account(connector), detail: detail,
                                       isDestructive: destructive, reconcile: reconcile) {
            do { try await perform(); return .confirmed }
            catch CommandError.timedOut { return .unknown }
            catch { return .recoverableFailure(WorkErrorText.describe(error)) }
        }
        guard operations.state(for: kind, target: target) == .unknown else {
            if !operations.request(request) { showToast(AppText("app.anIdenticalOperationIsAlreadyIn", "Já existe uma operação igual em andamento.")) }
            return
        }
        Task {
            await operations.reconcile(kind: kind, target: target)
            if operations.state(for: kind, target: target) == .confirmed {
                showToast(AppText("app.titleAlreadyCompletedOnTheService", "\(title): já estava concluído no serviço.", title))
                workRefreshToken += 1
            } else {
                operations.request(request)
            }
        }
    }
}
