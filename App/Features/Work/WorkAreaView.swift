import SwiftUI
import Domain
import Application
import Adapters

/// Seções de uma área de trabalho de conector (GitHub, Azure Repos/Boards/Pipelines).
enum WorkSection: String, CaseIterable, Hashable {
    case pullRequests, issues, repositories, actions
}

/// Termos de cada provedor para a mesma área de trabalho.
struct WorkVocabulary {
    var issues = UIText(.githubIssues)
    var actions = UIText(.githubActions)
    var pipelinesTitle = UIText(.workWorkflows)
    var allPullRequests = UIText(.workAllInvolvingMe)
    var dispatchable = UIText(.workDispatchable)
    var notDispatchable = UIText(.workNotDispatchable)
    var rerunFailedDetail: AppText? = AppText("work.rerunFailedDetail", "Repete somente os jobs que falharam.")
    /// Pipelines pertencem ao projeto (Azure) em vez de a um repositório (GitHub).
    var pipelinesInProject = false

    static let gitHub = WorkVocabulary()
    static let azure = WorkVocabulary(issues: UIText(.commonWorkItems), actions: UIText(.workPipelines), pipelinesTitle: UIText(.workPipelines),
                                      allPullRequests: UIText(.workAllRepositories), dispatchable: UIText(.workPipelineDispatchable),
                                      notDispatchable: UIText(.workPipelineNotDispatchable), rerunFailedDetail: AppText("work.rerunSameBranch", "Inicia uma nova execução na mesma branch."),
                                      pipelinesInProject: true)

    func label(_ section: WorkSection) -> UIText {
        switch section {
        case .pullRequests: UIText(.commonPullRequests)
        case .issues: issues
        case .repositories: UIText(.commonRepositories)
        case .actions: actions
        }
    }
}

/// Estado carregado de uma área de trabalho. Mantém o último resultado ao falhar (offline).
@MainActor
@Observable
final class WorkAreaState {
    var repositories: [Repository] = []
    var pullRequests: [PullRequest] = []
    var issues: [WorkItem] = []
    var runs: [PipelineRun] = []
    var pipelines: [Pipeline] = []
    var selectedRepository: String?
    /// Projetos da conexão, quando ela não está presa a um.
    var projects: [String] = []
    var error: AppText?
    var loading = false
    var log: (run: PipelineRun, text: String)?
}

struct WorkAreaView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    let connector: ConnectorID
    let title: UIText
    let sections: [WorkSection]
    let vocabulary: WorkVocabulary
    /// Repositório fixo, escolhido fora desta tela.
    let repository: String?
    /// Aparência da área do Azure: cabeçalho com origem, filtros com rótulo e um cartão por linha.
    let usesCards: Bool
    @State private var search = ""
    @State private var section: WorkSection
    @State private var state = WorkAreaState()
    @State private var newPR = false
    @State private var newIssue = false

    init(connector: ConnectorID, title: UIText, sections: [WorkSection], vocabulary: WorkVocabulary = .gitHub, repository: String? = nil, usesCards: Bool = false) {
        self.usesCards = usesCards
        self.connector = connector
        self.title = title
        self.sections = sections
        self.vocabulary = vocabulary
        self.repository = repository
        _section = State(initialValue: sections.first ?? .pullRequests)
    }

    private var account: String? { model.account(connector) }
    private var isOffline: Bool { if case .offline = model.connectors.states[connector] { true } else { false } }
    private var project: String? { model.connectors.states[connector]?.details?.project }
    private var automationScope: String? { vocabulary.pipelinesInProject ? project ?? selectedProject : repository ?? state.selectedRepository }
    private var preferredProject: String? { model.preferences.selectedProjects[connector.rawValue] }
    /// O último projeto escolhido, se ainda existir, ou o primeiro.
    private var selectedProject: String? {
        preferredProject.flatMap { state.projects.contains($0) ? $0 : nil } ?? state.projects.first
    }
    private func port<P>(_ type: P.Type) -> P? { model.composition.port(connector, type) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header {
                Button(UIText(.panelRefresh), systemImage: "arrow.clockwise") { Task { await load() } }
                    .buttonStyle(WSButtonStyle(variant: .quiet))
                    .disabled(state.loading)
                if section == .pullRequests {
                    Button(UIText(.githubNewPullRequest), systemImage: "plus") { newPR = true }
                        .buttonStyle(WSButtonStyle(variant: .primary)).disabled(isOffline)
                }
                if section == .issues {
                    Button(UIText(.githubNewIssue), systemImage: "plus") { newIssue = true }
                        .buttonStyle(WSButtonStyle(variant: .primary)).disabled(isOffline)
                }
            }
            if sections.count > 1 {
                SegmentedFilters(options: sections.map { ($0, vocabulary.label($0)) }, selection: $section)
            }
            if usesCards {
                cardFilters
            } else if repository == nil, (section == .actions && !vocabulary.pipelinesInProject) || (section == .pullRequests && !state.repositories.isEmpty) {
                repositoryPicker.padding(.bottom, Size.space3)
            }
            if !usesCards, choosesProject { ProjectPicker(projects: state.projects, selection: projectSelection) }
            if isOffline {
                InlineNotice(tone: .warning, title: UIText(.commonOffline), detail: UIText(.workOfflineHint)) {}
                    .padding(.bottom, Size.space3)
            }
            if let error = state.error {
                InlineNotice(tone: .warning, title: UIText(.teamsUpdateFailed), detail: UIText(error)) {
                    Button(UIText(.conversationTryAgain)) { Task { await load() } }.buttonStyle(WSButtonStyle(variant: .link))
                }
                .padding(.bottom, Size.space3)
            }
            content
        }
        .task(id: TaskKey(section: section, repo: state.selectedRepository, project: preferredProject, token: model.workRefreshToken)) { await load() }
        // A busca de uma seção não vale para a outra.
        .onChange(of: section) { search = "" }
        .interfaceSheet(isPresented: $newPR) { PullRequestForm(connector: connector, repositories: state.repositories, initial: state.selectedRepository) }
        .interfaceSheet(isPresented: $newIssue) { IssueForm(connector: connector, repositories: state.repositories) }
        .interfaceSheet(isPresented: Binding(get: { state.log != nil }, set: { if !$0 { state.log = nil } })) {
            if let log = state.log { LogSheet(run: log.run, text: log.text) }
        }
    }

    struct TaskKey: Hashable { let section: WorkSection; let repo: String?; let project: String?; let token: Int }

    @ViewBuilder private func header(@ViewBuilder actions: () -> some View) -> some View {
        let subtitle = UIText.verbatim([repository ?? model.displayName(connector), account].compactMap { $0 }.joined(separator: " · "))
        if usesCards {
            AzureHeader(source: title, symbol: section == .actions ? "play" : "folder", title: vocabulary.label(section), subtitle: subtitle, actions: actions)
        } else {
            ViewHeader(title: title, subtitle: subtitle, actions: actions)
        }
    }

    /// Só faz sentido escolher quando a conexão alcança vários projetos.
    private var choosesProject: Bool { section == .actions && vocabulary.pipelinesInProject && project == nil && state.projects.count > 1 }

    private var projectSelection: Binding<String?> {
        Binding(get: { selectedProject }, set: { chosen in
            state.runs = []
            state.pipelines = []
            model.updatePreferences { $0.selectedProjects[connector.rawValue] = chosen }
        })
    }

    private var repositorySelection: Binding<String> {
        Binding(get: { state.selectedRepository ?? "" }, set: { state.selectedRepository = $0.isEmpty ? nil : $0 })
    }

    @ViewBuilder private var cardFilters: some View {
        if section == .pullRequests || section == .repositories {
            HStack(alignment: .bottom, spacing: Size.space3) {
                AzureSearchField(placeholder: section == .pullRequests ? UIText(.workTitleOrId) : UIText(.workRepositoryName), identifier: "azure-repos-search", text: $search)
                if section == .pullRequests, !state.repositories.isEmpty {
                    AzureSelect(label: UIText(.commonRepository), options: [("", vocabulary.allPullRequests)] + state.repositories.map { ($0.scope, .verbatim($0.scope)) },
                                selection: repositorySelection)
                        .frame(width: 220)
                }
            }
            .padding(.bottom, Size.space5)
        } else if choosesProject {
            AzureSelect(label: UIText(.workProject), options: state.projects.map { (Optional($0), .verbatim($0)) }, selection: projectSelection)
                .frame(width: 280)
                .padding(.bottom, Size.space5)
        }
    }

    private func matches(_ text: String) -> Bool {
        let query = search.trimmingCharacters(in: .whitespaces)
        return !usesCards || query.isEmpty || text.localizedStandardContains(query)
    }

    private var repositoryPicker: some View {
        Picker(UIText(.commonRepository), selection: repositorySelection) {
            if section == .pullRequests { Text(vocabulary.allPullRequests).tag("") }
            ForEach(state.repositories) { Text($0.scope).tag($0.scope) }
        }
        .clickableCursor()
        .frame(maxWidth: 360)
        .accessibilityLabel(UIText(.commonRepository))
    }

    @ViewBuilder private var content: some View {
        if state.loading && isEmpty {
            HStack { ProgressView().controlSize(.small); Text(UIText(.teamsLoading)).type(Typo.metadata) }
        } else {
            switch section {
            case .pullRequests: pullRequestList
            case .issues: issueList
            case .repositories: repositoryList
            case .actions: actionsList
            }
        }
    }

    private var isEmpty: Bool {
        switch section {
        case .pullRequests: state.pullRequests.isEmpty
        case .issues: state.issues.isEmpty
        case .repositories: state.repositories.isEmpty
        case .actions: state.runs.isEmpty && state.pipelines.isEmpty
        }
    }

    // MARK: Listas

    @ViewBuilder private var pullRequestList: some View {
        if state.pullRequests.isEmpty {
            EmptyState(message: UIText(.workNoOpenPullRequests), symbol: "arrow.triangle.pull")
        } else {
            let visible = state.pullRequests.filter { matches("#\($0.number) \($0.title)") }
            if usesCards { AzureCount(text: UIText(.workPullRequestCount(count: visible.count))) }
            if visible.isEmpty { EmptyState(message: UIText(.workNoPullRequestFound)) }
            WorkRows(cards: usesCards) {
                ForEach(visible) { pr in
                    ListRow(symbol: "arrow.triangle.pull", title: .verbatim("#\(pr.number) · \(pr.title)"),
                            detail: .verbatim([pr.repository, pr.author, pr.sourceBranch.map { "\($0) → \(pr.targetBranch ?? "")" }]
                                .compactMap { $0 }.joined(separator: " · ")), showsChevron: false) {
                        HStack(spacing: Size.space2) {
                            pr.checksPill
                            pr.statePill
                            Menu {
                                Button(UIText(.githubApprove)) { review(pr, .approve) }
                                Button(UIText(.githubRequestChanges)) { review(pr, .requestChanges) }
                                Button(UIText(.githubComment)) { review(pr, .comment) }
                                Divider()
                                ForEach(MergeMethod.allCases, id: \.self) { method in
                                    Button(UIText(.workMergeMethod(label: method.label))) { merge(pr, method) }
                                }
                                Divider()
                                if let url = pr.url { Button(UIText(.panelOpenInBrowser)) { openURL(url) } }
                            } label: { Image(systemName: "ellipsis") }
                                .clickableCursor()
                                .menuStyle(.borderlessButton).fixedSize()
                                .disabled(isOffline)
                                .accessibilityLabel(UIText(.workPullRequestActions(number: "\(pr.number)")))
                        }
                    } action: { if let url = pr.url { openURL(url) } }
                }
            }
        }
    }

    @ViewBuilder private var issueList: some View {
        if state.issues.isEmpty {
            EmptyState(message: UIText(.workNoIssueAssigned), symbol: "smallcircle.filled.circle")
        } else {
            GroupedList {
                ForEach(state.issues) { item in
                    ListRow(symbol: item.isOpen ? "smallcircle.filled.circle" : "checkmark.circle", title: .verbatim("#\(item.number) · \(item.title)"),
                            detail: .verbatim(([item.scope] + item.labels).joined(separator: " · ")), showsChevron: false) {
                        HStack(spacing: Size.space2) {
                            Pill(text: item.isOpen ? UIText(.githubIssueOpen) : UIText(.githubIssueClosed), tone: item.isOpen ? .good : .neutral)
                            Button(item.isOpen ? UIText(.workClose) : UIText(.workReopen)) { changeIssue(item, item.isOpen ? .close : .reopen) }
                                .buttonStyle(WSButtonStyle(variant: .quiet))
                                .disabled(isOffline)
                                .accessibilityLabel(item.isOpen ? UIText(.workCloseIssueNumber(number: "\(item.number)")) : UIText(.workReopenIssueNumber(number: "\(item.number)")))
                        }
                    } action: { if let url = item.url { openURL(url) } }
                }
            }
        }
    }

    @ViewBuilder private var repositoryList: some View {
        if state.repositories.isEmpty {
            EmptyState(message: UIText(.workNoRepositories), symbol: "folder")
        } else {
            let visible = state.repositories.filter { matches($0.scope) }
            if usesCards { AzureCount(text: UIText(.workRepositoryCount(count: visible.count))) }
            if visible.isEmpty { EmptyState(message: UIText(.githubNoRepositoryFound)) }
            WorkRows(cards: usesCards) {
                ForEach(visible) { repo in
                    ListRow(symbol: repo.isPrivate ? "lock" : "folder", title: .verbatim(repo.scope),
                            detail: .joined([repo.detail.map(UIText.verbatim), repo.defaultBranch.map { UIText(.workDefaultBranch(value: $0)) }])) {
                        EmptyView()
                    } action: {
                        state.selectedRepository = repo.scope
                        section = sections.contains(.pullRequests) ? .pullRequests : section
                    }
                }
            }
        }
    }

    @ViewBuilder private var actionsList: some View {
        if automationScope == nil {
            EmptyState(message: vocabulary.pipelinesInProject ? UIText(.workNoProjects) : UIText(.workChooseRepositoryForRuns),
                       symbol: "play")
        } else {
            VStack(alignment: .leading, spacing: Size.space4) {
                if !state.pipelines.isEmpty {
                    SectionTitle(text: vocabulary.pipelinesTitle)
                    WorkRows(cards: usesCards) {
                        ForEach(state.pipelines) { p in
                            ListRow(symbol: "gearshape.2", title: .verbatim(p.name),
                                    detail: p.canDispatch == true ? vocabulary.dispatchable : vocabulary.notDispatchable,
                                    showsChevron: false) {
                                if p.canDispatch == true {
                                    Button(UIText(.workRun)) { dispatch(p) }
                                        .buttonStyle(WSButtonStyle(variant: .quiet))
                                        .disabled(isOffline)
                                        .accessibilityLabel(UIText(.workRunNamed(name: p.name)))
                                }
                            } action: {}
                        }
                    }
                }
                SectionTitle(text: UIText(.workRuns))
                if state.runs.isEmpty {
                    EmptyState(message: UIText(.workNoRecentRuns))
                } else {
                    WorkRows(cards: usesCards) {
                        ForEach(state.runs) { run in
                            ListRow(symbol: "play.circle", title: .verbatim(run.title),
                                    detail: .joined([.verbatim([run.pipeline, run.branch, run.event].compactMap { $0 }.joined(separator: " · ")),
                                                     run.createdAt.map(UIText.relative)]), showsChevron: false) {
                                HStack(spacing: Size.space2) {
                                    run.statusPill
                                    Menu {
                                        Button(UIText(.workViewLog)) { showLog(run) }
                                        if run.isActive { Button(UIText(.workCancelRun)) { cancel(run) } }
                                        else { Button(UIText(.workRerun)) { rerun(run) } }
                                        if let url = run.url { Button(UIText(.panelOpenInBrowser)) { openURL(url) } }
                                    } label: { Image(systemName: "ellipsis") }
                                        .clickableCursor()
                                        .menuStyle(.borderlessButton).fixedSize()
                                        .accessibilityLabel(UIText(.workRunActions(title: run.title)))
                                }
                            } action: { showLog(run) }
                        }
                    }
                }
            }
        }
    }

    // MARK: Carregamento

    private func load() async {
        state.loading = true
        defer { state.loading = false }
        do {
            if state.repositories.isEmpty || section == .repositories, let repos = port((any RepositoriesPort).self) {
                state.repositories = try await repos.listRepositories()
            }
            switch section {
            case .pullRequests:
                if let prs = port((any PullRequestsPort).self) { state.pullRequests = try await prs.listPullRequests(repository: state.selectedRepository) }
            case .issues:
                if let items = port((any WorkItemsPort).self) { state.issues = try await items.listAssigned() }
            case .repositories: break
            case .actions:
                if !vocabulary.pipelinesInProject && repository == nil && state.selectedRepository == nil { state.selectedRepository = state.repositories.first?.scope }
                if vocabulary.pipelinesInProject && project == nil {
                    let projects = try await model.loadProjects(on: connector)
                    guard !Task.isCancelled else { return }
                    state.projects = projects
                }
                if let scope = automationScope, let auto = port((any AutomationsPort).self) {
                    async let runs = auto.listRuns(scope: scope)
                    async let pipelines = auto.listPipelines(scope: scope)
                    let found = try await (runs, pipelines)
                    guard !Task.isCancelled else { return }
                    (state.runs, state.pipelines) = found
                }
            }
            state.error = nil
        } catch {
            guard !Task.isCancelled else { return }
            state.error = WorkErrorText.describe(error)
        }
    }

    // MARK: Operações (sempre com confirmação)

    private func request(_ kind: String, _ title: AppText, target: String, detail: AppText? = nil, destructive: Bool = false,
                         reconcile: (@MainActor @Sendable () async -> Bool)? = nil, _ perform: @escaping @MainActor @Sendable () async throws -> Void) {
        let accepted = model.operations.request(OperationRequest(
            kind: kind, title: title, target: target, account: account, detail: detail, isDestructive: destructive, reconcile: reconcile) {
                do { try await perform(); return .confirmed }
                catch let error as CommandError where error == .timedOut(seconds: 30) { return .unknown }
                catch { return .recoverableFailure(WorkErrorText.describe(error)) }
            })
        if !accepted { model.showToast(UIText(.workOperationPending)) }
    }

    private func review(_ pr: PullRequest, _ action: ReviewAction) { model.requestReview(pr, action, on: connector) }
    private func merge(_ pr: PullRequest, _ method: MergeMethod) { model.requestMerge(pr, method, on: connector) }

    private func changeIssue(_ item: WorkItem, _ change: WorkItemChange) {
        guard let port = port((any WorkItemsPort).self) else { return }
        let closing = change == .close
        request(closing ? "close" : "reopen", closing ? AppText("work.closeIssueNumber", "Fechar issue #\(item.number)", "\(item.number)")
                    : AppText("work.reopenIssueNumber", "Reabrir issue #\(item.number)", "\(item.number)"), target: item.id) {
            _ = try await port.change(item, change)
        }
    }

    private func dispatch(_ p: Pipeline) {
        guard let port = port((any AutomationsPort).self) else { return }
        // No Azure a branch padrão é a do próprio pipeline (ref vazio).
        let ref = vocabulary.pipelinesInProject ? "" : state.repositories.first { $0.scope == p.scope }?.defaultBranch ?? "main"
        let noun = vocabulary.pipelinesInProject ? "pipeline" : "workflow"
        request("dispatch", AppText("work.runNoun", "Executar \(noun) \(p.name)", noun, p.name), target: ref.isEmpty ? p.scope : "\(p.scope) · \(ref)",
                detail: ref.isEmpty ? AppText("work.runsPipelineDefault", "Inicia o pipeline na branch padrão dele.") : AppText("work.dispatchesWorkflow", "Dispara o workflow na branch \(ref).", ref)) {
            try await port.dispatch(p, ref: ref)
        }
    }

    private func cancel(_ run: PipelineRun) {
        guard let port = port((any AutomationsPort).self) else { return }
        request("cancel-run", AppText("work.cancelRun", "Cancelar execução"), target: "\(run.scope) · \(run.title)", destructive: true) { try await port.cancel(run) }
    }

    private func rerun(_ run: PipelineRun) {
        guard let port = port((any AutomationsPort).self) else { return }
        request("rerun", AppText("work.rerun", "Executar novamente"), target: "\(run.scope) · \(run.title)",
                detail: vocabulary.pipelinesInProject ? vocabulary.rerunFailedDetail : run.status == .failed ? vocabulary.rerunFailedDetail : nil) { try await port.rerun(run) }
    }

    private func showLog(_ run: PipelineRun) {
        guard let port = port((any AutomationsPort).self) else { return }
        Task {
            do { state.log = (run, try await port.log(run)) }
            catch { model.showToast(WorkErrorText.describe(error)) }
        }
    }
}

/// Linhas numa superfície só, com divisórias, ou um cartão por linha.
private struct WorkRows<Content: View>: View {
    let cards: Bool
    @ViewBuilder var content: Content

    var body: some View {
        if cards {
            VStack(spacing: Size.space2) {
                Group(subviews: content) { rows in
                    ForEach(rows) { row in
                        row.frame(minHeight: Size.workItemMinHeight)
                            .clipShape(RoundedRectangle(cornerRadius: Size.radiusCard))
                            .surface(radius: Size.radiusCard)
                    }
                }
            }
        } else {
            GroupedList { content }
        }
    }
}

enum WorkErrorText {
    static func describe(_ error: Error) -> AppText {
        switch error {
        case WorkError.conflict: AppText("work.conflict", "O item mudou no serviço. Atualize e tente de novo.")
        case WorkError.notPermitted(let m): m
        case WorkError.failed(let e): e.shownText
        case CommandError.timedOut: AppText("work.timedOut", "O serviço não respondeu a tempo.")
        case CommandError.notFound: AppText("work.toolNotFound", "Ferramenta não encontrada. Verifique em Configurações.")
        default: AppText("work.unexpected", "Falha inesperada.")
        }
    }
}

extension ReviewAction {
    var label: AppText {
        switch self {
        case .approve: AppText("work.approve", "Aprovar")
        case .requestChanges: AppText("work.requestChangesIn", "Solicitar alterações em")
        case .comment: AppText("work.comment", "Comentar")
        }
    }
}

/// Nomes do Git, iguais nos dois idiomas.
extension MergeMethod {
    var label: String {
        switch self {
        case .merge: "Merge"
        case .squash: "Squash"
        case .rebase: "Rebase"
        }
    }
}

extension PullRequest {
    @ViewBuilder var statePill: some View {
        switch state {
        case .draft: Pill(text: UIText(.dashboardDraft), tone: .neutral)
        case .merged: Pill(text: UIText(.dashboardMerged), tone: .good)
        case .closed: Pill(text: UIText(.githubStateClosed), tone: .neutral)
        case .open:
            switch review {
            case .approved: Pill(text: UIText(.dashboardApproved), symbol: "checkmark", tone: .good)
            case .changesRequested: Pill(text: UIText(.workChangesRequested), tone: .warning)
            case .reviewRequired: Pill(text: UIText(.workAwaitingReview), tone: .busy)
            case .none: Pill(text: UIText(.githubStateOpen), tone: .neutral)
            }
        }
    }
    @ViewBuilder var checksPill: some View {
        switch checks {
        case .failing: Pill(text: UIText(.workChecksFailed), symbol: "xmark", tone: .error)
        case .pending: Pill(text: UIText(.workChecksPending), tone: .busy)
        case .passing: Pill(text: UIText(.workChecksPassed), symbol: "checkmark", tone: .good)
        case .none: EmptyView()
        }
    }
}

extension PipelineRun {
    var statusPill: Pill {
        switch status {
        case .queued: Pill(text: UIText(.workQueued), tone: .busy)
        case .running: Pill(text: UIText(.workRunRunning), tone: .busy)
        case .succeeded: Pill(text: UIText(.workRunCompleted), symbol: "checkmark", tone: .good)
        case .failed: Pill(text: UIText(.activityStateFailed), symbol: "xmark", tone: .error)
        case .cancelled: Pill(text: UIText(.workRunCancelled), tone: .neutral)
        case .other: Pill(text: UIText(.workRunOther), tone: .neutral)
        }
    }
}

struct LogSheet: View {
    @Environment(\.dismiss) private var dismiss
    let run: PipelineRun
    let text: String
    var body: some View {
        VStack(alignment: .leading, spacing: Size.space3) {
            Text(UIText(.workLogTitle(title: run.title))).type(Typo.sectionTitle)
            ScrollView {
                Text(text.isEmpty ? UIText(.workEmptyLog) : .verbatim(text)).font(.system(size: 12, design: .monospaced))
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(Size.space3).surface()
            HStack { Spacer(); Button(UIText(.commonClose)) { dismiss() }.buttonStyle(WSButtonStyle()).keyboardShortcut(.cancelAction) }
        }
        .padding(Size.space6).frame(width: 720, height: 520).background(Palette.overlay)
    }
}
