import Foundation
import Observation
import Domain
import Application
import Adapters

/// Dados da barra lateral que vão além do status. Só são consultados com a tela do Git aberta.
struct GitPanelDetails: Equatable {
    var totals: [GitChange.ID: GitLineTotals] = [:]
    var stashes: [GitStash] = []
    var stashDates: [String: Date] = [:]
    var head: GitHead?
    var lastFetch: Date?
    /// Branch que recebe o trabalho e quantos commits de cada branch faltam nela.
    var mergeDestination: String?
    var commitsAhead: [String: Int] = [:]
}

/// Repositório ou worktree onde está o trabalho de uma sessão.
struct GitLocation: Equatable {
    let root: String
    let status: GitStatus
    /// Não é a pasta principal do repositório.
    let isWorktree: Bool
}

@MainActor
@Observable
final class GitController {
    let screen = GitScreenModel()
    private let git: any LocalGitPort
    private var rootsByWorkspace: [String: [String]] = [:]
    private var repositoryByWorkspace: [String: String] = [:]
    /// Abas abertas por repositório.
    private var tabs: [String: GitTabs] = [:]
    /// Resoluções em andamento, por repositório e caminho. Saem quando o conflito acaba.
    private var merges: [String: [String: GitMergeSession]] = [:]
    /// Edições do diff ainda não gravadas, por repositório e caminho.
    private var edits: [String: [String: GitDiffEditSession]] = [:]
    /// Cresce ao descartar uma edição, para o editor voltar ao texto do arquivo.
    private(set) var editRevision = 0
    private var drafts: [String: String] = [:]
    private var workspace = ""
    private var refreshID = UUID()
    private var openID = UUID()
    private var diffID = UUID()
    private var detailsID = UUID()
    @ObservationIgnored private var revealID = UUID()

    private(set) var statuses: [String: GitStatus] = [:]
    private(set) var busy: Set<String> = []
    private(set) var activeOperation: GitOperation?
    private(set) var isLoading = false
    private(set) var error: AppText?
    private(set) var diff: String?
    private(set) var details: [String: GitPanelDetails] = [:]
    /// Fim de linha do arquivo selecionado.
    private(set) var lineEnding: GitLineEnding?
    private(set) var historyRevision = UUID()
    /// A tela de Git está aberta. Sem ela, o diff não é consultado; status e contagem do trilho continuam.
    @ObservationIgnored private var showsDiff = false

    /// Uma sessão de agente trabalha nesta pasta (trocar de branch mudaria os arquivos dela).
    var isCheckoutBusy: (String) -> Bool = { _ in false }

    /// Alguma sessão do app, mesmo parada, usa esta pasta.
    @ObservationIgnored var isUsedBySession: (String) -> Bool = { _ in false }

    /// Aviso curto no canto da tela.
    @ObservationIgnored var onNotice: (AppText, Tone) -> Void = { _, _ in }

    init(git: any LocalGitPort) { self.git = git }

    var roots: [String] { rootsByWorkspace[workspace, default: []] }
    var repository: String? { repositoryByWorkspace[workspace] }
    var count: Int { roots.reduce(0) { $0 + (statuses[$1]?.changedPathCount ?? 0) } }
    var hasConflicts: Bool { roots.contains { statuses[$0]?.changes.contains { $0.group == .conflict } == true } }
    var selectedChange: GitChange? {
        guard let repository, case .change(let change)? = openTabs.selected else { return nil }
        return statuses[repository]?.changes.first { $0.id == change.id }
    }
    var openTabs: GitTabs { repository.flatMap { tabs[$0] } ?? GitTabs() }
    var draft: String {
        get { repository.flatMap { drafts[$0] } ?? "" }
        set { if let repository { drafts[repository] = newValue } }
    }

    /// Pasta do projeto cujo Git está em exibição.
    var projectDirectory: String? { workspace.isEmpty ? nil : workspace }

    /// Troca a pasta do Git para a do projeto escolhido e atualiza o status.
    func selectProject(_ directory: String) async { await setWorkspace(directory) }

    func setWorkspace(_ directory: String?) async {
        let key = directory ?? ""
        if key != workspace {
            workspace = key
            refreshID = UUID()
            openID = UUID()
            diffID = UUID()
            activeOperation = nil
            isLoading = false
            diff = nil
            error = nil
        }
        if let directory, roots.isEmpty {
            isLoading = true
            defer { if key == workspace { isLoading = false } }
            do {
                let discovered = try await git.discover(in: directory)
                guard key == workspace, !Task.isCancelled else { return }
                rootsByWorkspace[key] = discovered
                repositoryByWorkspace[key] = discovered.first
                if discovered.isEmpty { error = AppText("git.noRepositories", "A área de trabalho não contém repositórios Git.") }
                else { await refresh() }
            } catch {
                if key == workspace, !Task.isCancelled { self.error = WorkspaceErrorText.describe(error) }
            }
        } else { await refresh() }
    }

    func open(_ directory: String) async {
        let key = workspace
        let id = UUID()
        openID = id
        isLoading = true
        defer { if id == openID { isLoading = false } }
        do {
            let root = try await git.root(at: directory)
            guard id == openID, !Task.isCancelled else { return }
            if !roots.contains(root) { rootsByWorkspace[key, default: []].append(root) }
            invalidateDiff()
            repositoryByWorkspace[key] = root
            activeOperation = nil
            await refresh()
        } catch {
            if id == openID, !Task.isCancelled { self.error = WorkspaceErrorText.describe(error) }
        }
    }

    /// Entre os repositórios de `project` e as worktrees deles, a pasta dos arquivos editados; sem edição, a de `base`.
    /// `nil` quando a pasta não tem repositório.
    func locate(in project: String, base: String, edited: [String]) async throws -> GitLocation? {
        let roots = try await git.discover(in: project)
        var folders = roots
        var linked: Set<String> = []
        for root in roots {
            // O Git lista a pasta principal primeiro.
            let worktrees = ((try? await git.worktrees(at: root)) ?? []).map(\.path)
            linked.formUnion(worktrees.dropFirst())
            folders += worktrees.filter { !folders.contains($0) }
        }
        var failure: (any Error)?
        while let folder = SessionGitFolder.choose(from: folders, edited: edited, base: base) {
            do {
                return GitLocation(root: folder, status: try await git.backgroundStatus(at: folder), isWorktree: linked.contains(folder))
            } catch {
                try Task.checkCancellation()
                // Uma worktree apagada do disco continua na lista do Git: tenta a próxima pasta.
                failure = failure ?? error
                folders.removeAll { $0 == folder }
            }
        }
        if let failure { throw failure }
        return nil
    }

    /// Mostra o projeto com a pasta da sessão selecionada. De dois pedidos seguidos, vale o último.
    func reveal(in project: String, base: String, edited: [String]) async {
        let id = UUID()
        revealID = id
        let location = try? await locate(in: project, base: base, edited: edited)
        guard id == revealID else { return }
        // Sem repositório, `setWorkspace` mostra o motivo na tela.
        await setWorkspace(project)
        guard let location, id == revealID, project == workspace else { return }
        if repository != location.root { screen.resetFilters() }
        await open(location.root)
    }

    func initialize(_ directory: String) async {
        await createRepository(at: directory) { try await git.initialize(at: directory) }
    }

    func clone(_ remote: String, into directory: String) async {
        await createRepository(at: directory) { try await git.clone(remote, into: directory) }
    }

    private func createRepository(at directory: String, operation: () async throws -> Void) async {
        guard !isLoading else { return }
        let key = workspace
        isLoading = true
        defer { if key == workspace { isLoading = false } }
        do {
            try await operation()
            if key == workspace { await open(directory) }
        } catch {
            if key == workspace { self.error = WorkspaceErrorText.describe(error) }
        }
    }

    func focus(_ root: String) async {
        let key = workspace
        if repository != root {
            activeOperation = nil
            invalidateDiff()
            screen.resetFilters()
        }
        repositoryByWorkspace[key] = root
        let operation = try? await git.operation(at: root)
        guard key == workspace, repository == root, !Task.isCancelled else { return }
        activeOperation = operation
        await loadDiff()
        await loadDetails()
    }

    func refresh(quietly: Bool = false) async {
        if quietly, isLoading || !busy.isEmpty { return }
        let id = UUID()
        refreshID = id
        if !quietly { error = nil }
        let previous = repository.flatMap { statuses[$0] }
        for root in roots where !busy.contains(root) || !quietly {
            do {
                let status = quietly ? try await git.backgroundStatus(at: root) : try await git.status(at: root)
                guard id == refreshID, !Task.isCancelled else { return }
                if var updated = tabs[root] {
                    let selected = updated.selected?.id
                    updated.reconcile(with: status)
                    if updated.selected?.id != selected, root == repository { invalidateDiff() }
                    if tabs[root] != updated { tabs[root] = updated }
                }
                if let open = merges[root] {
                    let conflicts = Set(status.changes.filter { $0.group == .conflict }.map(\.path))
                    if open.keys.contains(where: { !conflicts.contains($0) }) { merges[root] = open.filter { conflicts.contains($0.key) } }
                }
                dropVanishedEdits(at: root, status: status)
                // Só avisa as telas quando algo mudou: a consulta se repete a cada poucos segundos.
                if statuses[root] != status { statuses[root] = status }
            } catch {
                guard id == refreshID, !Task.isCancelled else { return }
                if statuses[root] != nil { statuses[root] = nil }
                if !quietly { self.error = WorkspaceErrorText.describe(error) }
            }
        }
        if let repository {
            let current = try? await git.operation(at: repository)
            if id == refreshID, repository == self.repository, !Task.isCancelled, activeOperation != current { activeOperation = current }
        } else if activeOperation != nil { activeOperation = nil }
        guard id == refreshID, !Task.isCancelled else { return }
        if !quietly { historyRevision = UUID() }
        await loadDiff(clearPrevious: !quietly)
        await loadDetails(onlyTotals: quietly && previous == repository.flatMap { statuses[$0] })
    }

    /// Atualização periódica do status, enquanto uma janela à vista usa o Git. Os comandos da pessoa não passam por aqui.
    @ObservationIgnored private(set) lazy var polling = makePolling(SystemPaceScheduler.shared)

    func makePolling(_ scheduler: any PaceScheduler) -> PeriodicRound {
        PeriodicRound(scheduler: scheduler, resume: .whenDue, pace: { RefreshPace($0).git },
                      hasResult: { [weak self] in self?.statuses.isEmpty == false }) { [weak self] in await self?.refresh(quietly: true) }
    }

    /// A tela de Git abriu: consulta o diff de novo, porque o arquivo pode ter mudado com o mesmo status.
    func showDiff() async {
        showsDiff = true
        await loadDiff()
        await loadDetails()
    }

    func hideDiff() {
        showsDiff = false
        invalidateDiff()
    }

    func select(_ change: GitChange, at root: String) async {
        await show(.change(change), at: root)
    }

    /// Abre a aba, ou volta para ela, e leva o teclado para o diff.
    func show(_ item: GitTabs.Item, at root: String) async {
        if tabs[root]?.selected?.id != item.id || repository != root { invalidateDiff() }
        let edited = (tabs[root]?.items ?? []).filter { hasEdit($0, at: root) }.map(\.id)
        tabs[root, default: GitTabs()].open(item, keeping: Set(edited))
        screen.currentHunk = 0
        screen.focusRequest += 1
        await focus(root)
    }

    func close(_ item: GitTabs.Item, at root: String) async {
        if case .change(let change) = item, hasEdit(item, at: root) {
            screen.confirmation = GitConfirmation(root: root, kind: .closeEdited(change))
            return
        }
        let selected = tabs[root]?.selected?.id
        tabs[root]?.close(item)
        guard root == repository, tabs[root]?.selected?.id != selected else { return }
        invalidateDiff()
        screen.currentHunk = 0
        await loadDiff()
    }

    func setIgnoresWhitespace(_ value: Bool) async {
        guard screen.ignoresWhitespace != value else { return }
        screen.ignoresWhitespace = value
        screen.currentHunk = 0
        await loadDiff()
    }

    // MARK: - Edição do diff

    func editSession(_ change: GitChange, at root: String) -> GitDiffEditSession? {
        change.group == .pending ? edits[root]?[change.path] : nil
    }

    func hasEdit(_ item: GitTabs.Item, at root: String) -> Bool {
        if case .change(let change) = item { editSession(change, at: root)?.isDirty == true } else { false }
    }

    func edit(_ change: GitChange, hunk: Int, text: String, of document: GitDiffDocument, at root: String) {
        guard change.group == .pending else { return }
        if let session = edits[root]?[change.path], session.isDirty || session.document.patch == document.patch {
            return session.edit(hunk, text: text)
        }
        let session = GitDiffEditSession(document: document)
        session.edit(hunk, text: text)
        if session.isDirty { edits[root, default: [:]][change.path] = session }
    }

    /// Grava no disco. Em qualquer falha, o texto digitado continua no editor.
    func saveEdit(_ change: GitChange, at root: String) async {
        guard let session = editSession(change, at: root), session.isDirty, session.phase == .editing, !busy.contains(root) else { return }
        if isBlockedByAgent(root) { return }
        session.phase = .saving
        let saved = await mutate(root) { try await git.edit(change, hunks: session.texts, from: session.document.patch, at: root) }
        session.phase = saved ? .saved : .editing
        guard let status = statuses[root] else { return }
        if saved, !status.changes.contains(where: { $0.id == change.id }) { edits[root]?[change.path] = nil }
        dropVanishedEdits(at: root, status: status)
    }

    /// O diff novo já está na tela: o texto gravado não precisa mais ser guardado.
    func finishSavedEdit(_ change: GitChange, at root: String) {
        if editSession(change, at: root)?.phase == .saved { edits[root]?[change.path] = nil }
    }

    func discardEdit(_ change: GitChange, at root: String) {
        guard let session = editSession(change, at: root), session.phase == .editing else { return }
        edits[root]?[change.path] = nil
        editRevision += 1
    }

    /// Sem a alteração não há onde gravar: a edição sai, com aviso.
    private func dropVanishedEdits(at root: String, status: GitStatus) {
        guard let open = edits[root], !open.isEmpty else { return }
        let pending = Set(status.changes.filter { $0.group == .pending }.map(\.path))
        for (path, session) in open where !pending.contains(path) && session.phase != .saving {
            edits[root]?[path] = nil
            if session.isDirty, session.phase == .editing {
                onNotice(AppText("git.editDropped", "A edição de \(URL(fileURLWithPath: path).lastPathComponent) foi descartada: o arquivo deixou de ter alterações pendentes.", URL(fileURLWithPath: path).lastPathComponent), .warning)
            }
        }
    }

    /// Preparar gravaria no índice a versão do disco, sem o que a pessoa acabou de digitar.
    private func isBlockedByEdit(_ changes: [GitChange], at root: String) -> Bool {
        guard let change = changes.first(where: { editSession($0, at: root)?.isDirty == true }) else { return false }
        onNotice(AppText("git.saveEditFirst", "Salve ou descarte a edição de \(change.name) antes de preparar.", change.name), .warning)
        return true
    }

    func changePreparation(_ changes: [GitChange], group: GitChangeGroup, at root: String) async {
        if isBlockedByEdit(changes, at: root) { return }
        await mutate(root) {
            try await git.updatePreparation(changes, group: group, at: root)
        }
    }

    func applyHunk(_ index: Int, lines: Set<Int>, patch: String, change: GitChange, at root: String) async {
        await mutate(root) { try await git.applyHunk(index, lines: lines, from: patch, change: change, at: root) }
    }

    private func revertHunk(_ index: Int, lines: Set<Int>, patch: String, change: GitChange, at root: String) async {
        if isBlockedByAgent(root) { return }
        await mutate(root) { try await git.revertHunk(index, lines: lines, from: patch, change: change, at: root) }
    }

    func stashes(at root: String) async throws -> [GitStash] {
        try await git.stashes(at: root)
    }

    func stashDiff(_ stash: GitStash, at root: String) async throws -> String {
        try await git.stashDiff(stash, at: root)
    }

    func updateStash(_ action: GitStashAction, at root: String) async {
        if case .drop = action {} else if isBlockedByAgent(root) { return }
        await mutate(root) { try await git.updateStash(action, at: root) }
    }

    func worktrees(at root: String) async throws -> [GitWorktree] {
        try await git.worktrees(at: root)
    }

    func addWorktree(_ path: String, branch: String, at root: String) async {
        await mutate(root) { try await git.addWorktree(path, branch: branch, at: root) }
    }

    func removeWorktree(_ path: String, at root: String) async {
        await mutate(root) {
            try await git.removeWorktree(path, at: root)
            forget(path)
        }
    }

    /// A pasta deixou de existir: sai das listas de todas as áreas de trabalho.
    private func forget(_ path: String) {
        for key in Array(rootsByWorkspace.keys) {
            rootsByWorkspace[key]?.removeAll { $0 == path }
            if repositoryByWorkspace[key] == path { repositoryByWorkspace[key] = rootsByWorkspace[key]?.first }
        }
        statuses[path] = nil
    }

    func finish(_ operation: GitOperation, abort: Bool, at root: String) async {
        await mutate(root) { try await git.finish(operation, abort: abort, at: root) }
    }

    // MARK: - Conflitos

    func mergeSession(_ change: GitChange, at root: String) -> GitMergeSession? { merges[root]?[change.path] }

    /// Lê o conflito na primeira vez; ao voltar para a aba, as decisões continuam como estavam.
    func openMerge(_ change: GitChange, at root: String) async {
        guard change.group == .conflict else { return }
        if let session = mergeSession(change, at: root), session.conflict != nil { return }
        await reloadMerge(change, at: root)
    }

    func reloadMerge(_ change: GitChange, at root: String) async {
        let session = mergeSession(change, at: root) ?? GitMergeSession()
        await session.load(path: change.path) { try await git.conflict(change, at: root) }
        // O conflito pode ter acabado durante a leitura.
        guard session.conflict != nil || session.failure != nil, statuses[root]?.changes.contains(change) == true else { return }
        if merges[root]?[change.path] !== session { merges[root, default: [:]][change.path] = session }
    }

    func applyMerge(_ change: GitChange, at root: String) async {
        guard let session = mergeSession(change, at: root), let result = session.result else { return }
        await finishConflict(change, original: session.conflict?.working, result: result, at: root)
    }

    /// Grava ou remove o arquivo e segue para o próximo conflito; sem outro, mostra o que ficou preparado.
    func finishConflict(_ change: GitChange, original: String?, result: String?, at root: String) async {
        let wasSelected = openTabs.selected?.id == .change(change.id)
        guard await mutate(root, operation: { try await git.resolve(change, original: original, with: result, at: root) }) else { return }
        onNotice(result == nil ? AppText("git.removed", "\(change.name) removido.", change.name)
            : AppText("git.mergedAndStaged", "\(change.name) mesclado e preparado.", change.name), .good)
        guard wasSelected, root == repository, let changes = statuses[root]?.changes else { return }
        if let next = changes.first(where: { $0.group == .conflict }) ?? changes.first(where: { $0.path == change.path && $0.group == .staged }) {
            await select(next, at: root)
        }
    }

    func references(at root: String) async throws -> [GitReference] {
        try await git.references(at: root)
    }

    func updateReference(_ action: GitReferenceAction, at root: String) async {
        switch action {
        case .switchBranch, .createAndSwitch, .track, .checkoutTag, .merge, .mergeCommit, .rebase, .cherryPick:
            if isBlockedByAgent(root) { return }
        case .createBranch, .renameBranch, .deleteBranch, .createTag: break
        }
        await mutate(root) { try await git.updateReference(action, at: root) }
    }

    // MARK: - Merge em outra branch

    /// O que a branch atual tem para levar; `nil` sem nada a oferecer.
    func mergeOffer(at root: String) -> GitMergeOffer? {
        guard let source = statuses[root]?.branch, let details = details[root], let destination = details.mergeDestination,
              source != destination, let commits = details.commitsAhead[source], commits > 0,
              root != repository || activeOperation == nil else { return nil }
        return GitMergeOffer(source: source, destination: destination, commits: commits)
    }

    func worktreeEntries(at root: String) async throws -> [GitWorktreeEntry] {
        let worktrees = try await git.worktrees(at: root)
        let target = await mergeTarget(at: root)
        var entries: [GitWorktreeEntry] = []
        for worktree in worktrees {
            // Uma pasta apagada fora do app continua na lista do Git, sem status.
            let status = try? await git.backgroundStatus(at: worktree.path)
            entries.append(GitWorktreeEntry(worktree: worktree, destination: target.destination,
                                            commits: worktree.branch.flatMap { target.ahead[$0] }, pending: status?.changedPathCount ?? 0))
        }
        return entries
    }

    private func mergeTarget(at root: String) async -> (destination: String?, ahead: [String: Int]) {
        async let standard = git.defaultBranch(at: root)
        guard let references = try? await git.references(at: root) else { return (nil, [:]) }
        let branches = references.filter { $0.kind == .branch }.map(\.name)
        guard let destination = GitMergePlan.destination(default: (try? await standard) ?? nil, among: branches) else { return (nil, [:]) }
        return (destination, (try? await git.commitsAhead(of: destination, at: root)) ?? [:])
    }

    /// Lê o que o merge faria e o que o impede agora.
    func reviewMerge(_ source: String, into destination: String, at root: String) async throws -> GitMergeReview {
        let worktrees = try await git.worktrees(at: root)
        guard let plan = GitMergePlan(source: source, destination: destination, worktrees: worktrees) else { throw LocalGitError.failed }
        async let preview = git.mergePreview(source: source, into: destination, at: root)
        async let folderStatus = git.status(at: plan.folder)
        async let operation = git.operation(at: plan.folder)
        async let standard = git.defaultBranch(at: root)
        let status = try await folderStatus
        var origin: GitStatus?
        if plan.runsInSourceFolder { origin = status }
        else if let path = plan.sourceFolder { origin = try? await git.status(at: path) }
        let tracked = Set(status.changes.filter { $0.code != "?" }.map(\.path)).count
        let main = GitMergePlan.destination(default: try await standard, among: worktrees.compactMap(\.branch) + [source, destination])
        return try await GitMergeReview(
            plan: plan, preview: preview,
            folder: .init(changes: tracked, operation: operation, isAgentWorking: isCheckoutBusy(plan.folder)),
            pendingInSource: origin?.changedPathCount ?? 0, sessionUsesSource: plan.sourceFolder.map(isUsedBySession) ?? false,
            defaultBranch: main)
    }

    /// Executa o merge que a pessoa revisou. Se algo mudou desde então, nada roda.
    func merge(_ review: GitMergeReview, pushing: Bool = false, cleaning: Bool = false) async -> GitMergeOutcome {
        guard let root = repository else { return .failed }
        let plan = review.plan, key = workspace
        let folders = Set([root, plan.folder] + [plan.sourceFolder].compactMap { $0 })
        guard folders.isDisjoint(with: busy) else { return .stale }
        busy.formUnion(folders)
        defer { busy.subtract(folders) }
        guard let current = try? await reviewMerge(plan.source, into: plan.destination, at: root),
              current == review, current.canMerge else { return .stale }

        var failure: AppText?
        do {
            if plan.switchesBranch { try await git.updateReference(.switchBranch(plan.destination), at: plan.folder) }
            try await git.updateReference(.mergeCommit(GitReference(name: plan.source, kind: .branch)), at: plan.folder)
        } catch { failure = WorkspaceErrorText.describe(error) }

        if let failure {
            let stopped = (try? await git.operation(at: plan.folder)) == .merge
            // Sem merge em andamento, a pasta volta para onde estava.
            if !stopped, plan.switchesBranch, let previous = plan.folderBranch {
                try? await git.updateReference(.switchBranch(previous), at: plan.folder)
            }
            guard key == workspace else { return stopped ? .conflicts : .failed }
            if stopped { await open(plan.folder) } else { await refresh() }
            guard key == workspace else { return stopped ? .conflicts : .failed }
            if stopped, let first = statuses[plan.folder]?.changes.first(where: { $0.group == .conflict }) {
                await select(first, at: plan.folder)
                onNotice(AppText("git.mergeStopped", "O merge parou em conflitos. Resolva-os e use Continuar."), .warning)
                return .conflicts
            }
            error = failure
            return .failed
        }

        // A partir daqui o merge está feito: uma falha é só do passo seguinte.
        if key == workspace { await open(plan.folder) }
        var step = AppText("git.stepPush", "o envio ao remoto")
        do {
            if pushing {
                if statuses[plan.folder]?.upstream == nil { try await publishBranch(plan.folder) }
                else { try await git.updateRemote(.push, at: plan.folder) }
            }
            if cleaning {
                if case .worktreeAndBranch(let path) = current.cleanup {
                    step = AppText("git.stepWorktree", "a remoção da worktree")
                    try await git.removeWorktree(path, at: plan.folder)
                    forget(path)
                }
                switch current.cleanup {
                case .worktreeAndBranch, .branch:
                    step = AppText("git.stepBranch", "a exclusão da branch")
                    try await git.updateReference(.deleteBranch(plan.source), at: plan.folder)
                case .blockedByChanges, .blockedBySession, nil: break
                }
            }
        } catch {
            let reason = WorkspaceErrorText.describe(error)
            failure = AppText("git.mergedButFailed", "\(plan.source) foi mesclada na \(plan.destination), mas \(step) falhou. \(reason)",
                              plan.source, plan.destination, step, reason)
        }
        guard key == workspace else { return .merged }
        if pushing || cleaning { await refresh() }
        guard key == workspace else { return .merged }
        if let failure { error = failure }
        else { onNotice(pushing
            ? AppText("git.mergedAndPushed", "\(plan.source) mesclada na \(plan.destination) e enviada.", plan.source, plan.destination)
            : AppText("git.mergedInto", "\(plan.source) mesclada na \(plan.destination).", plan.source, plan.destination), .good) }
        return .merged
    }

    func log(at root: String) async throws -> [GitRevision] {
        try await git.log(allBranches: screen.showsAllBranches, at: root)
    }

    func commitDetails(_ commit: GitCommit, at root: String) async throws -> GitCommitDetails {
        try await git.commitDetails(commit, at: root)
    }

    func revisions(of path: String, at root: String) async throws -> [GitRevision] {
        try await git.revisions(of: path, at: root)
    }

    func compare(_ reference: GitReference, at root: String) async throws -> String {
        try await git.compare(reference, at: root)
    }

    func blame(_ change: GitChange, at root: String) async throws -> GitBlame {
        try await git.blame(change, at: root)
    }

    func remotes(at root: String) async throws -> [String] {
        try await git.remotes(at: root)
    }

    func remoteRevision(remote: String, branch: String, at root: String) async throws -> String {
        try await git.remoteRevision(remote: remote, branch: branch, at: root)
    }

    func updateRemote(_ action: GitRemoteAction, at root: String) async {
        if case .pull = action, isBlockedByAgent(root) { return }
        await mutate(root) { try await git.updateRemote(action, at: root) }
    }

    /// Pull e push. Sem remota acompanhada, publica a branch.
    func synchronize(_ root: String) async {
        if statuses[root]?.upstream == nil { return await publish(root) }
        guard !isBlockedByAgent(root) else { return }
        if await mutate(root, operation: { try await git.synchronize(at: root) }) { onNotice(AppText("git.branchSynced", "Branch sincronizada."), .good) }
    }

    func push(_ root: String) async {
        if statuses[root]?.upstream == nil { return await publish(root) }
        if await mutate(root, operation: { try await git.updateRemote(.push, at: root) }) { onNotice(AppText("git.commitsPushed", "Commits enviados."), .good) }
    }

    private func publish(_ root: String) async {
        if await mutate(root, operation: { try await publishBranch(root) }) { onNotice(AppText("git.branchPublished", "Branch publicada."), .good) }
    }

    /// Publica em `origin` ou no único remoto. Com vários sem `origin`, a pessoa escolhe em Remotos.
    private func publishBranch(_ root: String) async throws {
        guard let branch = statuses[root]?.branch, branch != "(detached)" else { throw GitPanelError.detachedHead }
        let remotes = try await git.remotes(at: root)
        guard let remote = remotes.first(where: { $0 == "origin" }) ?? (remotes.count == 1 ? remotes[0] : nil) else {
            screen.sheet = .remotes
            throw remotes.isEmpty ? GitPanelError.noRemote : GitPanelError.chooseRemote
        }
        try await git.updateRemote(.publish(remote: remote, branch: branch), at: root)
    }

    /// Busca no remoto e relê o repositório. Sem remotos, só relê.
    func fetch(_ root: String) async {
        await mutate(root) {
            if try await !git.remotes(at: root).isEmpty { try await git.updateRemote(.fetchDefault, at: root) }
        }
    }

    func checkout(_ reference: GitReference, among references: [GitReference], at root: String) async {
        let action: GitReferenceAction
        switch reference.kind {
        case .branch: action = .switchBranch(reference.name)
        case .tag: action = .checkoutTag(reference.name)
        case .remote:
            let exists = references.contains { $0.kind == .branch && $0.name == reference.localName }
            action = exists ? .switchBranch(reference.localName) : .track(reference)
        }
        await updateReference(action, at: root)
        if error == nil { onNotice(AppText("git.nowOn", "Agora em \(reference.localName).", reference.localName), .neutral) }
    }

    /// Texto do erro mostrado na tela já foi lido.
    func dismissError() { error = nil }

    private func isBlockedByAgent(_ root: String) -> Bool {
        guard isCheckoutBusy(root) else { return false }
        error = AppText("git.agentWorkingHere", "Uma sessão de agente está trabalhando nesta pasta. Espere o turno terminar ou use uma sessão em worktree.")
        return true
    }

    func recover(_ action: GitRecovery, at root: String) async {
        switch action {
        case .discard, .discardAll, .revert: if isBlockedByAgent(root) { return }
        case .amend, .amendKeepingMessage, .undoLocalCommit: break
        }
        await mutate(root) { try await git.recover(action, at: root) }
    }

    /// Commit pela caixa de mensagem: confere o que falta, pergunta antes de preparar tudo e segue para o envio.
    func requestCommit(then followUp: GitCommitFollowUp = .none) async {
        guard let root = repository, let status = statuses[root], !busy.contains(root) else { return }
        guard activeOperation == nil || status.changes.contains(where: { $0.group == .conflict }) else {
            onNotice(AppText("git.finishWithContinue", "Conclua a operação em andamento com Continuar."), .warning)
            return
        }
        let amending = screen.isAmending(root)
        screen.isMessageMissing = false
        switch status.commitStep(message: draft, amending: amending) {
        case .conflicts: onNotice(AppText("git.resolveBeforeCommit", "Resolva os conflitos antes de fazer commit."), .error)
        case .nothingToCommit: onNotice(AppText("git.nothingToCommit", "Não há alterações para fazer commit."), .neutral)
        case .missingMessage: screen.isMessageMissing = true
        case .prepareAll(let changes):
            screen.confirmation = GitConfirmation(root: root, kind: .prepareAndCommit(changes, then: followUp))
        case .ready: await commit(at: root, amending: amending, preparing: [], then: followUp)
        }
    }

    /// Executa o que a pessoa acabou de confirmar.
    func perform(_ confirmation: GitConfirmation) async {
        let root = confirmation.root
        screen.confirmation = nil
        switch confirmation.kind {
        case .discard(let changes):
            if isBlockedByAgent(root) { return }
            for change in changes { discardEdit(change, at: root) }
            await recover(.discardAll(changes), at: root)
        case .closeEdited(let change):
            discardEdit(change, at: root)
            await close(.change(change), at: root)
        case .revertHunk(let index, let lines, let patch, let change):
            await revertHunk(index, lines: lines, patch: patch, change: change, at: root)
        case .removeConflict(let change, let original): await finishConflict(change, original: original, result: nil, at: root)
        case .cherryPick(let commit):
            await updateReference(.cherryPick(commit), at: root)
            report(AppText("git.commitApplied", "Commit \(commit.shortID) aplicado.", commit.shortID), at: root)
        case .revert(let commit):
            await recover(.revert(commit), at: root)
            report(AppText("git.commitReverted", "Commit \(commit.shortID) revertido.", commit.shortID), at: root)
        case .prepareAndCommit(let changes, let followUp):
            await commit(at: root, amending: false, preparing: changes, then: followUp)
        case .dropStash(let stash): await updateStash(.drop(stash), at: root)
        case .undoCommit: await undoCommit(at: root)
        case .abort(let operation): await finish(operation, abort: true, at: root)
        }
    }

    private func commit(at root: String, amending: Bool, preparing changes: [GitChange], then followUp: GitCommitFollowUp) async {
        if isBlockedByEdit(changes, at: root) { return }
        if followUp == .synchronize, isBlockedByAgent(root) { return }
        let message = drafts[root, default: ""]
        let hasMessage = !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard hasMessage || amending else { return }
        let done = await mutate(root) {
            if !changes.isEmpty {
                let status = try await git.status(at: root)
                guard Set(status.changes) == Set(changes) else { throw LocalGitError.staleDiff }
                try await git.updatePreparation(changes, group: .pending, at: root)
            }
            if amending { try await git.recover(hasMessage ? .amend(message) : .amendKeepingMessage, at: root) }
            else { try await git.commit(message, at: root) }
            // O commit já existe: um erro no envio não devolve a mensagem.
            if drafts[root] == message { drafts[root] = nil }
            screen.setAmending(false, at: root)
            switch followUp {
            case .none: break
            case _ where statuses[root]?.upstream == nil: try await publishBranch(root)
            case .push: try await git.updateRemote(.push, at: root)
            case .synchronize: try await git.synchronize(at: root)
            }
        }
        guard done else { return }
        let commit = "Commit" + (details[root]?.head.map { " " + $0.shortID } ?? "")
        let text = switch (amending, followUp == .none) {
        case (false, true): AppText("git.commitCreated", "\(commit) criado.", commit)
        case (false, false): AppText("git.commitCreatedPushed", "\(commit) criado e enviado.", commit)
        case (true, true): AppText("git.commitAmended", "\(commit) emendado.", commit)
        case (true, false): AppText("git.commitAmendedPushed", "\(commit) emendado e enviado.", commit)
        }
        onNotice(text, .good)
    }

    /// Parar em conflito é um passo da operação, não uma falha: a faixa e os arquivos mostram como seguir.
    private func report(_ success: AppText, at root: String) {
        guard error != nil else { return onNotice(success, .good) }
        guard !isCheckoutBusy(root), root == repository, activeOperation != nil, hasConflicts else { return }
        error = nil
        onNotice(AppText("git.stoppedOnConflicts", "O Git parou em conflitos. Resolva-os e use Continuar."), .warning)
    }

    private func undoCommit(at root: String) async {
        let done = await mutate(root) {
            let head = try await git.head(at: root)
            try await git.recover(.undoLocalCommit, at: root)
            if let head, drafts[root, default: ""].isEmpty { drafts[root] = head.message }
        }
        if done { onNotice(AppText("git.commitUndone", "Commit desfeito. As alterações continuam preparadas."), .good) }
    }

    @discardableResult
    private func mutate(_ root: String, operation: () async throws -> Void) async -> Bool {
        guard busy.insert(root).inserted else { return false }
        defer { busy.remove(root) }
        let key = workspace
        var failure: AppText?
        do { try await operation() }
        catch { failure = WorkspaceErrorText.describe(error) }
        if key == workspace {
            await refresh()
            if key == workspace, let failure { error = failure }
        }
        return failure == nil
    }

    private func loadDetails(onlyTotals: Bool = false) async {
        guard showsDiff, let root = repository else { return }
        let id = UUID()
        detailsID = id
        var updated = details[root] ?? GitPanelDetails()
        if let totals = try? await git.lineTotals(at: root) { updated.totals = totals }
        if !onlyTotals {
            async let stashes = git.stashes(at: root)
            async let dates = git.stashDates(at: root)
            async let head = git.head(at: root)
            async let lastFetch = git.lastFetch(at: root)
            async let target = mergeTarget(at: root)
            updated.stashes = (try? await stashes) ?? []
            updated.stashDates = (try? await dates) ?? [:]
            updated.head = try? await head
            updated.lastFetch = await lastFetch
            (updated.mergeDestination, updated.commitsAhead) = await target
        }
        guard id == detailsID, !Task.isCancelled, details[root] != updated else { return }
        details[root] = updated
    }

    private func invalidateDiff() {
        diffID = UUID()
        diff = nil
        lineEnding = nil
    }

    private func loadDiff(clearPrevious: Bool = true) async {
        let id = UUID()
        diffID = id
        if clearPrevious { diff = nil }
        if showsDiff, let root = repository, case .revision(let revision)? = openTabs.selected {
            // Um commit não muda: a consulta periódica não o lê de novo.
            // A página do commit inteiro mostra os arquivos; cada um abre o próprio diff.
            guard diff == nil, revision.file != nil else { return }
            do {
                let loaded = try await git.commitDiff(revision.commit, file: revision.file, at: root)
                if id == diffID, !Task.isCancelled { diff = loaded }
            } catch {
                if id == diffID, !Task.isCancelled { self.error = WorkspaceErrorText.describe(error) }
            }
            return
        }
        guard showsDiff, let root = repository, let change = selectedChange else {
            if diff != nil { diff = nil }
            return
        }
        do {
            // O conflito tem leitura própria, em `openMerge`.
            if change.group != .conflict {
                let updated = try await git.diff(change, ignoringWhitespace: screen.ignoresWhitespace, at: root)
                if id == diffID, !Task.isCancelled, diff != updated { diff = updated }
            }
            guard clearPrevious || lineEnding == nil, change.code != "D" else { return }
            let ending = try? await git.lineEnding(of: change.path, at: root)
            if id == diffID, !Task.isCancelled, lineEnding != ending { lineEnding = ending }
        } catch {
            if id == diffID, !Task.isCancelled { self.error = WorkspaceErrorText.describe(error) }
        }
    }
}

/// Commits da branch atual que podem ir para a principal.
struct GitMergeOffer: Equatable {
    let source: String
    let destination: String
    let commits: Int
}

struct GitWorktreeEntry: Identifiable, Equatable {
    let path: String
    let branch: String?
    /// Branch que recebe o trabalho e commits que faltam nela; `nil` quando não dá para saber.
    let destination: String?
    let commits: Int?
    let pending: Int
    var id: String { path }

    init(worktree: GitWorktree, destination: String?, commits: Int?, pending: Int) {
        path = worktree.path
        branch = worktree.branch
        self.destination = destination
        self.commits = commits
        self.pending = pending
    }
}

/// `stale`: a situação mudou depois da revisão e nada foi executado.
enum GitMergeOutcome { case merged, conflicts, stale, failed }

enum GitPanelError: AppTextError {
    case noRemote, chooseRemote, detachedHead

    var text: AppText {
        switch self {
        case .noRemote: AppText("git.noRemote", "O repositório não tem remoto. Adicione um em Remotos para publicar a branch.")
        case .chooseRemote: AppText("git.chooseRemote", "Há mais de um remoto. Escolha em Remotos onde publicar a branch.")
        case .detachedHead: AppText("git.detachedHeadPublish", "O HEAD está destacado. Crie uma branch antes de publicar.")
        }
    }
}
