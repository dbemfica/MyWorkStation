import Foundation
import Observation
import Domain

// MARK: Portas

/// Pontos de restauração dos arquivos com o Git: commits guardados em referências privadas,
/// sem mexer no índice, na branch nem no histórico do usuário.
public protocol WorkspaceCheckpointPort: Sendable {
    /// Grava o estado atual dos arquivos (inclusive não rastreados) em `ref`; `nil` fora de um repositório.
    func checkpoint(at directory: String, ref: String) async throws -> String?
    /// Diferença entre dois pontos; `to == nil` compara com o estado atual.
    func diff(from: String, to: String?, at directory: String) async throws -> String
    /// O que mudou desde o ponto `commit`, com um ponto novo gravado em `ref`; `nil` sem suporte ou fora de um repositório.
    func changes(since commit: String, at directory: String, ref: String) async throws -> WorkspaceStep?
    /// Mudanças ainda não commitadas (inclusive arquivos novos).
    func uncommittedDiff(at directory: String) async throws -> String
    /// Volta os arquivos ao ponto `commit`, guardando antes o estado atual em `backupRef`.
    func restore(_ commit: String, at directory: String, backupRef: String) async throws
}

extension WorkspaceCheckpointPort {
    public func changes(since commit: String, at directory: String, ref: String) async throws -> WorkspaceStep? { nil }
}

/// Mudanças entre um ponto e o estado atual da pasta.
public struct WorkspaceStep: Hashable, Sendable {
    /// Ponto de onde parte a próxima comparação.
    public var commit: String
    /// Raiz do repositório, de onde partem os caminhos do diff.
    public var root: String
    public var patch: String

    public init(commit: String, root: String, patch: String) {
        self.commit = commit
        self.root = root
        self.patch = patch
    }
}

/// Operações de Git da sessão (worktree, commit e envio).
public protocol SessionGitPort: Sendable {
    func root(at directory: String) async throws -> String
    func currentBranch(at directory: String) async throws -> String?
    /// Branch padrão do remoto `origin` (ex.: `main`), se conhecida.
    func defaultBranch(at directory: String) async throws -> String?
    func remoteURL(_ name: String, at directory: String) async throws -> String?
    func addWorktree(_ path: String, branch: String, at directory: String) async throws
    func removeWorktree(_ path: String, at directory: String) async throws
    func worktrees(at directory: String) async throws -> [GitWorktree]
    /// `git add -A` seguido de `git commit -m`.
    func commitAll(_ message: String, at directory: String) async throws
    /// Envia a branch e define o upstream (`push -u`).
    func publish(remote: String, branch: String, at directory: String) async throws
}

// MARK: Tipos

public enum ChangeScope: Hashable, Sendable {
    /// O que o turno aberto por esta mensagem mudou.
    case turn(UUID)
    /// Tudo desde o primeiro turno da sessão nesta pasta.
    case session
    /// O que ainda não foi commitado.
    case uncommitted
}

public enum AuxiliaryTextKind: Hashable, Sendable {
    case sessionTitle, branchName, commitMessage, pullRequest
}

/// Repositório remoto reconhecido a partir da URL do `origin`.
public struct RemoteRepository: Hashable, Sendable {
    public enum Kind: Hashable, Sendable { case github, azureDevOps }
    public var kind: Kind
    /// Escopo no formato do conector: `dono/repo` (GitHub) ou `projeto/repo` (Azure DevOps).
    public var scope: String

    public init(kind: Kind, scope: String) {
        self.kind = kind
        self.scope = scope
    }

    /// Nomes com espaço ou acento vêm codificados na URL; o conector usa o nome real.
    private static func azureScope(_ project: String, _ repository: String) -> String {
        "\(project.removingPercentEncoding ?? project)/\(repository.removingPercentEncoding ?? repository)"
    }

    public static func parse(_ url: String) -> RemoteRepository? {
        var text = url.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasSuffix(".git") { text.removeLast(4) }
        func parts(after marker: String) -> [String]? {
            guard let range = text.range(of: marker) else { return nil }
            return text[range.upperBound...].split(separator: "/").map(String.init)
        }
        if let p = parts(after: "github.com:") ?? parts(after: "github.com/"), p.count >= 2 {
            return RemoteRepository(kind: .github, scope: "\(p[0])/\(p[1])")
        }
        if let p = parts(after: "ssh.dev.azure.com:v3/"), p.count >= 3 {
            return RemoteRepository(kind: .azureDevOps, scope: azureScope(p[1], p[2]))
        }
        if let p = parts(after: "dev.azure.com/"), let git = p.firstIndex(of: "_git"), git >= 2, git + 1 < p.count {
            return RemoteRepository(kind: .azureDevOps, scope: azureScope(p[git - 1], p[git + 1]))
        }
        if text.contains(".visualstudio.com/"), let p = parts(after: ".visualstudio.com/"),
           let git = p.firstIndex(of: "_git"), git >= 1, git + 1 < p.count {
            return RemoteRepository(kind: .azureDevOps, scope: azureScope(p[git - 1], p[git + 1]))
        }
        return nil
    }
}

/// Onde o PR da sessão será aberto.
public struct PullRequestTarget: Hashable, Sendable {
    public var connector: ConnectorID
    public var repository: String
    public var sourceBranch: String
    public var targetBranch: String

    public init(connector: ConnectorID, repository: String, sourceBranch: String, targetBranch: String) {
        self.connector = connector
        self.repository = repository
        self.sourceBranch = sourceBranch
        self.targetBranch = targetBranch
    }
}

/// Worktree criado pelo app que nenhuma sessão usa mais.
public struct OrphanWorktree: Identifiable, Sendable {
    public var worktree: GitWorktree
    public var repositoryRoot: String
    public var id: String { worktree.path }
}

/// Prompts e limpeza dos textos auxiliares gerados pelo agente.
public enum AuxiliaryText {
    public static let diffLimit = 30_000

    public static func prompt(_ kind: AuxiliaryTextKind, title: String, firstMessage: String, diff: String) -> String {
        let diff = diff.count > diffLimit ? String(diff.prefix(diffLimit)) + "\n[diff cortado]" : diff
        switch kind {
        case .sessionTitle:
            return """
            Dê um título curto (até 6 palavras, em português) para uma conversa que começa com a mensagem abaixo. \
            Responda só com o título, sem aspas.

            \(firstMessage)
            """
        case .branchName:
            return """
            Sugira um nome curto de branch Git (minúsculas, palavras separadas por hífen, sem prefixo) para o trabalho abaixo. \
            Responda só com o nome.

            Título: \(title)
            \(firstMessage)
            """
        case .commitMessage:
            return """
            Escreva a mensagem de commit em português para as mudanças abaixo: uma primeira linha curta no imperativo, \
            uma linha em branco e, se ajudar, um parágrafo curto. Responda só com a mensagem.

            \(diff)
            """
        case .pullRequest:
            return """
            Escreva o título e a descrição de um pull request em português para as mudanças abaixo. \
            Responda no formato:
            Título: <título curto>

            <descrição em Markdown>

            Contexto: \(title)

            \(diff)
            """
        }
    }

    /// Tira cercas de código, aspas e espaços em volta.
    public static func clean(_ text: String) -> String {
        var lines = text.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n")
        if lines.first?.hasPrefix("```") == true { lines.removeFirst() }
        if lines.last?.hasPrefix("```") == true { lines.removeLast() }
        var result = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        for quote in ["\"", "“", "'", "`"] where result.hasPrefix(quote) && result.count > 1 {
            result.removeFirst()
            if let last = result.last, ["\"", "”", "'", "`"].contains(String(last)) { result.removeLast() }
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func pullRequest(from text: String) -> (title: String, body: String) {
        var lines = clean(text).components(separatedBy: "\n")
        guard !lines.isEmpty else { return ("", "") }
        var title = lines.removeFirst()
        for prefix in ["Título:", "Titulo:", "Title:", "# "] where title.hasPrefix(prefix) {
            title = String(title.dropFirst(prefix.count))
        }
        let body = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return (title.trimmingCharacters(in: .whitespaces), body)
    }

    /// `sessao/<palavras-com-hifen>`, só ASCII, até 48 caracteres.
    public static func branchName(from text: String) -> String {
        let folded = clean(text).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "pt_BR")).lowercased()
        var slug = ""
        for scalar in folded.unicodeScalars {
            if ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar) { slug.unicodeScalars.append(scalar) }
            else if !slug.hasSuffix("-") && !slug.isEmpty { slug += "-" }
        }
        while slug.hasSuffix("-") { slug.removeLast() }
        if slug.hasPrefix("sessao-") { slug.removeFirst("sessao-".count) }
        if slug.isEmpty { slug = "nova-sessao" }
        let prefix = "sessao/"
        var name = prefix + slug
        if name.count > 48 {
            name = String(name.prefix(48))
            while name.hasSuffix("-") { name.removeLast() }
        }
        return name
    }

    /// Regras de `git check-ref-format` que importam aqui, sem chamar o Git.
    public static func isValidBranch(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= 200, !name.hasPrefix("-"), !name.hasPrefix("/"), !name.hasSuffix("/"),
              !name.hasSuffix("."), !name.hasSuffix(".lock"), !name.contains(".."), !name.contains("//"),
              !name.contains("@{"), name != "@" else { return false }
        let forbidden = CharacterSet(charactersIn: " ~^:?*[\\").union(.controlCharacters).union(.whitespacesAndNewlines)
        return name.unicodeScalars.allSatisfy { !forbidden.contains($0) && $0.isASCII }
    }

    public static func checkpointRef(_ session: SessionID, message: UUID, after: Bool) -> String {
        "refs/myworkstation/checkpoints/\(session.rawValue.uuidString)/\(message.uuidString)-\(after ? "depois" : "antes")"
    }

    /// Última foto tirada durante um turno. Uma por sessão: cada comparação substitui a anterior.
    public static func stepRef(_ session: SessionID) -> String { "refs/myworkstation/passos/\(session.rawValue.uuidString)" }

    public static func backupRef(_ session: SessionID, date: Date = Date()) -> String {
        "refs/myworkstation/backups/\(session.rawValue.uuidString)/\(Int(date.timeIntervalSince1970 * 1000))"
    }
}

// MARK: Controlador

/// Diff de um turno fechado: os dois pontos são fixos, então o resultado também é.
struct TurnDiffKey: Hashable {
    let directory: String
    let before: String
    let after: String

    /// `nil` com o turno aberto, que se compara com a pasta como ela está agora.
    init?(_ checkpoint: FileCheckpoint) {
        guard let after = checkpoint.after else { return nil }
        directory = checkpoint.directory
        before = checkpoint.before
        self.after = after
    }
}

/// Últimos diffs de turnos, inclusive os vazios, com limite de tamanho em bytes.
struct TurnDiffCache {
    /// Custo fixo por entrada, para que muitos diffs vazios também tenham limite.
    static let entryCost = 200
    private let limit: Int
    private var entries: [TurnDiffKey: (files: [PatchFile], cost: Int)] = [:]
    private var order: [TurnDiffKey] = []
    private var size = 0

    init(limit: Int) { self.limit = limit }

    func files(for key: TurnDiffKey) -> [PatchFile]? { entries[key]?.files }

    mutating func store(_ files: [PatchFile], for key: TurnDiffKey) {
        let cost = files.reduce(Self.entryCost) { $0 + $1.patch.utf8.count }
        guard cost <= limit, entries[key] == nil else { return }
        entries[key] = (files, cost)
        order.append(key)
        size += cost
        while size > limit { size -= entries.removeValue(forKey: order.removeFirst())?.cost ?? 0 }
    }
}

/// Arquivos, código e Git da sessão: mudanças por turno, reverter arquivos, worktree próprio,
/// commit, envio e PR (com confirmação) e textos auxiliares gerados pelo agente.
@MainActor
@Observable
public final class SessionWorkspaceController {
    /// Configurações → Conversa: o agente gera o título depois do primeiro turno.
    public var generateSessionTitles = false
    /// Agente dos textos auxiliares; `nil` usa o agente da sessão.
    public var auxiliarySelection: AgentSelection?
    public let worktreeFolder: String

    @ObservationIgnored private let sessions: SessionsController
    @ObservationIgnored private let git: (any SessionGitPort)?
    @ObservationIgnored private let checkpoints: (any WorkspaceCheckpointPort)?
    @ObservationIgnored private let operations: OperationsController
    @ObservationIgnored private let pullRequests: @MainActor (RemoteRepository.Kind) -> (ConnectorID, any PullRequestsPort)?
    @ObservationIgnored private let account: @MainActor (ConnectorID) -> String?
    @ObservationIgnored private var turnDiffs = TurnDiffCache(limit: 8_000_000)
    @ObservationIgnored private var turnLoads: [TurnDiffKey: Task<[PatchFile], any Error>] = [:]
    @ObservationIgnored private var titleTasks: [Task<Void, Never>] = []
    @ObservationIgnored private var titled: Set<SessionID> = []

    public init(sessions: SessionsController, git: (any SessionGitPort)?, checkpoints: (any WorkspaceCheckpointPort)?,
                operations: OperationsController, worktreeFolder: String,
                pullRequests: @escaping @MainActor (RemoteRepository.Kind) -> (ConnectorID, any PullRequestsPort)?,
                account: @escaping @MainActor (ConnectorID) -> String? = { _ in nil }) {
        self.sessions = sessions
        self.git = git
        self.checkpoints = checkpoints
        self.operations = operations
        self.worktreeFolder = worktreeFolder
        self.pullRequests = pullRequests
        self.account = account
        sessions.onTurnCompleted = { [weak self] id in self?.turnCompleted(id) }
    }

    public var hasGit: Bool { git != nil }

    private func kind(of connector: ConnectorID) -> RemoteRepository.Kind {
        connector == ConnectorID("azure-devops") ? .azureDevOps : .github
    }

    private func fail(_ code: String, _ message: AppText, _ recovery: AppText? = nil) -> NormalizedError {
        NormalizedError(code: code, message: message, recovery: recovery)
    }

    private func directory(_ id: SessionID) throws -> String {
        guard let dir = sessions.session(id)?.workingDirectory else {
            throw fail("no-folder", AppText("core.theSessionHasNoWorkingFolder", "A sessão não tem pasta de trabalho."), AppText("core.chooseAProjectWithAFolder", "Escolha um projeto com pasta para a sessão."))
        }
        return dir
    }

    // MARK: Mudanças

    public func changes(_ id: SessionID, _ scope: ChangeScope) async throws -> [PatchFile] {
        guard let checkpoints, let s = sessions.session(id) else {
            throw fail("no-checkpoints", AppText("core.changesRequireGitInTheSession", "As mudanças precisam do Git na pasta da sessão."))
        }
        let patch: String
        switch scope {
        case .turn(let messageID):
            guard let cp = s.fileCheckpoint(for: messageID) else {
                throw fail("no-checkpoint", AppText("core.thisTurnHasNoRestorePoint", "Este turno não tem ponto de restauração (pasta fora do Git ou turno antigo)."))
            }
            if let key = TurnDiffKey(cp) { return try await turnFiles(key, checkpoints) }
            patch = try await checkpoints.diff(from: cp.before, to: cp.after, at: cp.directory)
        case .session:
            guard let base = s.sessionBaseCheckpoint else {
                throw fail("no-checkpoint", AppText("core.theSessionDoesntHaveTurnsWith", "A sessão ainda não tem turnos com ponto de restauração nesta pasta."))
            }
            patch = try await checkpoints.diff(from: base.before, to: nil, at: base.directory)
        case .uncommitted:
            patch = try await checkpoints.uncommittedDiff(at: try directory(id))
        }
        return await Self.split(patch)
    }

    /// Arquivos de um turno fechado que já foram consultados; `nil` quando ainda não foram, ou o turno está aberto.
    public func loadedTurnFiles(_ id: SessionID, _ messageID: UUID) -> [PatchFile]? {
        guard let key = sessions.projection(id)?.thread.checkpoint(for: messageID).flatMap(TurnDiffKey.init) else { return nil }
        return turnDiffs.files(for: key)
    }

    /// Dois pontos fixos dão sempre o mesmo diff: consulta o Git uma vez e divide a consulta entre pedidos simultâneos.
    private func turnFiles(_ key: TurnDiffKey, _ port: any WorkspaceCheckpointPort) async throws -> [PatchFile] {
        if let files = turnDiffs.files(for: key) { return files }
        // Tarefa própria: cancelar quem pediu primeiro não derruba os outros.
        let load = turnLoads[key] ?? Task {
            defer { turnLoads[key] = nil }
            let files = await Self.split(try await port.diff(from: key.before, to: key.after, at: key.directory))
            turnDiffs.store(files, for: key)
            return files
        }
        turnLoads[key] = load
        return try await load.value
    }

    /// Fora da thread principal: um patch grande leva milissegundos para separar.
    @concurrent private nonisolated static func split(_ patch: String) async -> [PatchFile] { PatchFile.split(patch) }

    public func canRevertFiles(_ id: SessionID, toBefore messageID: UUID) -> Bool {
        guard checkpoints != nil, !sessions.isRunning(id), let s = sessions.session(id), !s.status.isActive, !s.isRunningSequence else { return false }
        return s.fileCheckpoint(for: messageID) != nil
    }

    /// Volta os arquivos ao estado de antes da mensagem. O estado atual fica guardado numa referência de backup.
    public func revertFiles(_ id: SessionID, toBefore messageID: UUID) async throws {
        guard canRevertFiles(id, toBefore: messageID), let checkpoints,
              let cp = sessions.session(id)?.fileCheckpoint(for: messageID) else {
            throw fail("no-checkpoint", AppText("core.thereIsNoRestorePointFor", "Não há ponto de restauração para esta mensagem."))
        }
        let backup = AuxiliaryText.backupRef(id)
        try await checkpoints.restore(cp.before, at: cp.directory, backupRef: backup)
        sessions.appendSystemMessage(id, AppText("core.filesRevertedToBeforeThisMessage", "Arquivos revertidos para antes desta mensagem. O estado anterior ficou guardado em \(backup).", backup))
    }

    // MARK: Worktree

    public func createSessionInWorktree(from directory: String, project: String, branch: String) async throws -> SessionID {
        guard let git else { throw fail("no-git", AppText("core.gitIsntAvailable", "O Git não está disponível.")) }
        guard AuxiliaryText.isValidBranch(branch) else {
            throw fail("invalid-branch", AppText("core.invalidBranchNameBranch", "Nome de branch inválido: \(branch).", branch), AppText("core.useLettersNumbersHyphensAndSlashes", "Use letras, números, hífens e barras, sem espaços."))
        }
        let root = try await git.root(at: directory)
        let name = URL(fileURLWithPath: root).lastPathComponent + "-" + UUID().uuidString.prefix(8).lowercased()
        let path = URL(fileURLWithPath: worktreeFolder).appendingPathComponent(name).path
        try await git.addWorktree(path, branch: branch, at: root)
        let id = sessions.createSession(project: project, workingDirectory: path)
        sessions.setWorktree(id, SessionWorktree(path: path, branch: branch, repositoryRoot: root))
        return id
    }

    /// Worktrees na pasta do app que nenhuma sessão usa, nos repositórios das sessões e nos indicados.
    public func orphanWorktrees(repositories: [String] = []) async -> [OrphanWorktree] {
        guard let git else { return [] }
        let used = Set(sessions.sessions.compactMap { $0.worktree?.path })
        let roots = Array(Set(sessions.sessions.compactMap { $0.worktree?.repositoryRoot } + repositories)).sorted()
        var result: [OrphanWorktree] = []
        for root in roots {
            guard let list = try? await git.worktrees(at: root) else { continue }
            for wt in list where wt.path.hasPrefix(worktreeFolder + "/") && !used.contains(wt.path) {
                result.append(OrphanWorktree(worktree: wt, repositoryRoot: root))
            }
        }
        return result
    }

    public func removeWorktree(_ orphan: OrphanWorktree) async throws {
        guard let git else { throw fail("no-git", AppText("core.gitIsntAvailable", "O Git não está disponível.")) }
        try await git.removeWorktree(orphan.worktree.path, at: orphan.repositoryRoot)
    }

    /// Outra sessão trabalha neste checkout: trocar de branch agora mudaria os arquivos dela.
    public func isCheckoutBusy(_ directory: String, except: SessionID? = nil) -> Bool {
        let target = URL(fileURLWithPath: directory).standardizedFileURL.path
        return sessions.sessions.contains { s in
            s.id != except && (s.status.isActive || s.isRunningSequence || sessions.isRunning(s.id))
                && s.workingDirectory.map { URL(fileURLWithPath: $0).standardizedFileURL.path } == target
        }
    }

    /// Alguma sessão, mesmo parada, trabalha nesta pasta ou dentro dela.
    public func isUsedBySession(_ directory: String) -> Bool {
        let target = URL(fileURLWithPath: directory).standardizedFileURL.path
        return sessions.sessions.contains { session in
            [session.workingDirectory, session.worktree?.path].compactMap { $0 }.contains {
                let path = URL(fileURLWithPath: $0).standardizedFileURL.path
                return path == target || path.hasPrefix(target + "/")
            }
        }
    }

    // MARK: Commit, envio e PR

    public func commit(_ id: SessionID, message: String) async throws {
        let message = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else { throw fail("empty-message", AppText("core.writeTheCommitMessage", "Escreva a mensagem do commit.")) }
        guard let git else { throw fail("no-git", AppText("core.gitIsntAvailable", "O Git não está disponível.")) }
        try await git.commitAll(message, at: try directory(id))
        let subject = message.components(separatedBy: "\n")[0]
        sessions.appendSystemMessage(id, AppText("notice.commitCreated", "Commit criado: \(subject)", subject))
    }

    /// Pede confirmação para enviar a branch atual ao `origin`.
    public func requestPush(_ id: SessionID) async -> Bool {
        guard let git, let dir = try? directory(id), let branch = try? await git.currentBranch(at: dir) else { return false }
        return operations.request(OperationRequest(
            kind: "session-push", title: AppText("core.pushBranch", "Enviar branch"), target: "origin · \(branch)", detail: .verbatim(dir)) {
                do {
                    try await git.publish(remote: "origin", branch: branch, at: dir)
                    return .confirmed
                } catch {
                    return .recoverableFailure((error as? NormalizedError)?.shownMessage ?? .diagnostic(String(describing: error)))
                }
            })
    }

    /// Repositório remoto (`origin`) de uma pasta; `nil` fora do Git ou em serviço desconhecido.
    public func remoteRepository(at directory: String) async -> RemoteRepository? {
        guard let git, let url = try? await git.remoteURL("origin", at: directory) else { return nil }
        return RemoteRepository.parse(url)
    }

    public func pullRequestTarget(_ id: SessionID) async throws -> PullRequestTarget {
        guard let git else { throw fail("no-git", AppText("core.gitIsntAvailable", "O Git não está disponível.")) }
        let dir = try directory(id)
        guard let url = try await git.remoteURL("origin", at: dir), let remote = RemoteRepository.parse(url) else {
            throw fail("unknown-remote", AppText("core.theOriginRemoteIsntOnGitHub", "O remoto origin não é do GitHub nem do Azure DevOps."))
        }
        guard let (connector, _) = pullRequests(remote.kind) else {
            let name = remote.kind == .github ? "GitHub" : "Azure DevOps"
            throw fail("pr-unavailable", AppText("core.connectNameToOpenThePull", "Conecte o \(name) para abrir o pull request.", name), AppText("core.settingsConnectors", "Configurações → Conectores."))
        }
        guard let branch = try await git.currentBranch(at: dir) else {
            throw fail("detached", AppText("core.theSessionFolderIsntOnA", "A pasta da sessão não está numa branch."))
        }
        let target = try await git.defaultBranch(at: dir) ?? "main"
        return PullRequestTarget(connector: connector, repository: remote.scope, sourceBranch: branch, targetBranch: target)
    }

    public func requestPullRequest(_ id: SessionID, target: PullRequestTarget, title: String, body: String, isDraft: Bool) -> Bool {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, target.sourceBranch != target.targetBranch,
              let (_, port) = pullRequests(kind(of: target.connector)) else { return false }
        let draft = PullRequestDraft(repository: target.repository, title: title, body: body,
                                     sourceBranch: target.sourceBranch, targetBranch: target.targetBranch, isDraft: isDraft)
        return operations.request(OperationRequest(
            kind: "session-pr", title: AppText("core.createPullRequest", "Criar pull request"),
            target: "\(target.repository) · \(target.sourceBranch) → \(target.targetBranch)",
            account: account(target.connector), detail: .verbatim("“\(title)”"),
            reconcile: { (try? await port.listPullRequests(repository: draft.repository))?.contains { $0.sourceBranch == draft.sourceBranch } ?? false }) { [weak self] in
                do {
                    let pr = try await port.createPullRequest(draft)
                    self?.sessions.setLinkedPullRequest(id, LinkedPullRequest(connector: target.connector, pullRequest: pr))
                    self?.sessions.appendSystemMessage(id, AppText("notice.pullRequestOpened", "Pull request aberto: \(pr.repository)#\(pr.number) — \(pr.title)", "\(pr.repository)#\(pr.number)", pr.title))
                    return .confirmed
                } catch {
                    return .recoverableFailure((error as? NormalizedError)?.shownMessage ?? .diagnostic(String(describing: error)))
                }
            })
    }

    public func refreshLinkedPullRequest(_ id: SessionID) async {
        guard let linked = sessions.session(id)?.linkedPullRequest,
              let (_, port) = pullRequests(kind(of: linked.connector)),
              let current = try? await port.pullRequest(repository: linked.pullRequest.repository, number: linked.pullRequest.number)
        else { return }
        sessions.setLinkedPullRequest(id, LinkedPullRequest(connector: linked.connector, pullRequest: current))
    }

    // MARK: Texto auxiliar

    public func canGenerate(for id: SessionID) -> Bool {
        guard let s = sessions.session(id) else { return false }
        let selection = sessions.auxiliarySelection(auxiliarySelection, for: s)
        return sessions.accounts?.block(selection.account) == nil && sessions.runtimeCapabilities(selection.account).textGeneration
    }

    public func generate(_ kind: AuxiliaryTextKind, for id: SessionID) async throws -> String {
        guard let s = sessions.session(id) else { throw fail("no-session", AppText("core.sessionNotFound", "Sessão não encontrada.")) }
        let selection = sessions.auxiliarySelection(auxiliarySelection, for: s)
        if let block = sessions.accounts?.block(selection.account) { throw block.error }
        guard let runtime = sessions.runtime(for: selection.account), runtime.runtimeCapabilities.textGeneration else {
            throw fail("generation-unsupported", AppText("core.theSelectedAgentDoesntGenerateAuxiliary", "O agente escolhido não gera textos auxiliares."),
                       AppText("core.chooseAnotherAgentInSettingsChat", "Escolha outro agente em Configurações → Conversa."))
        }
        var diff = ""
        if kind == .commitMessage || kind == .pullRequest, let checkpoints, let dir = s.workingDirectory {
            if kind == .pullRequest, let base = s.sessionBaseCheckpoint {
                diff = (try? await checkpoints.diff(from: base.before, to: nil, at: base.directory)) ?? ""
            }
            if diff.isEmpty { diff = (try? await checkpoints.uncommittedDiff(at: dir)) ?? "" }
        }
        let first = s.messages.first { $0.role == .user }?.text ?? s.draft
        let prompt = AuxiliaryText.prompt(kind, title: s.title, firstMessage: first, diff: diff)
        if let failure = await sessions.accounts?.verifyLogin(selection.account) { throw failure }
        let text = try await runtime.generateText(TextGenerationRequest(prompt: prompt, selection: selection,
                                                                        workingDirectory: s.workingDirectory))
        switch kind {
        case .branchName: return AuxiliaryText.branchName(from: text)
        case .sessionTitle: return AgentSession.suggestedTitle(for: AuxiliaryText.clean(text))
        case .commitMessage, .pullRequest: return AuxiliaryText.clean(text)
        }
    }

    private func turnCompleted(_ id: SessionID) {
        guard generateSessionTitles, !titled.contains(id), let s = sessions.session(id),
              s.messages.count(where: \.isTyped) == 1, let first = s.messages.first(where: \.isTyped),
              s.titleOrigin != .explicit, s.title == AgentSession.suggestedTitle(for: first.text), canGenerate(for: id) else { return }
        titled.insert(id)
        let original = s.title
        titleTasks.append(Task { [weak self] in
            guard let self, let title = try? await self.generate(.sessionTitle, for: id), !title.isEmpty,
                  title != AgentSession.defaultTitle, self.sessions.session(id)?.title == original else { return }
            self.sessions.applyGeneratedTitle(id, title)
        })
    }

    /// Espera os títulos em geração (testes).
    public func waitForTitles() async {
        let tasks = titleTasks
        titleTasks = []
        for task in tasks { await task.value }
    }
}
