import Foundation
import Observation
import Domain

/// O que vem depois do commit.
enum GitCommitFollowUp { case none, push, synchronize }

/// Pedido que só roda depois da confirmação.
struct GitConfirmation: Identifiable {
    enum Kind {
        case discard([GitChange])
        case closeEdited(GitChange)
        case revertHunk(Int, lines: Set<Int>, patch: String, change: GitChange)
        case removeConflict(GitChange, original: String?)
        case cherryPick(GitCommit)
        case revert(GitCommit)
        case prepareAndCommit([GitChange], then: GitCommitFollowUp)
        case dropStash(GitStash)
        case undoCommit
        case abort(GitOperation)
    }

    let id = UUID()
    let root: String
    let kind: Kind

    var title: String {
        switch kind {
        case .discard(let changes):
            changes.count == 1 ? "Descartar alterações em \(changes[0].name)?" : "Descartar \(changes.count) alterações?"
        case .closeEdited(let change): "Fechar \(change.name) sem salvar?"
        case .revertHunk(_, let lines, _, _): lines.isEmpty ? "Reverter este bloco?" : "Reverter as linhas selecionadas?"
        case .removeConflict(let change, _): "Remover \(change.name)?"
        case .cherryPick(let commit): "Aplicar o commit \(commit.shortID) aqui?"
        case .revert(let commit): "Reverter o commit \(commit.shortID)?"
        case .prepareAndCommit: "Nenhuma alteração preparada"
        case .dropStash: "Excluir este stash?"
        case .undoCommit: "Desfazer o último commit local?"
        case .abort(let operation): "Abortar \(operation.rawValue)?"
        }
    }

    var message: String {
        switch kind {
        case .discard(let changes):
            let new = changes.count { $0.code == "?" }
            let erased = new == 0 ? "" : new == 1
                ? "\n\n1 arquivo não rastreado será apagado do disco." : "\n\n\(new) arquivos não rastreados serão apagados do disco."
            return "Esta ação é definitiva: o Git não guarda uma cópia do que for descartado." + erased
        case .closeEdited: return "O que você digitou no diff e ainda não salvou se perde."
        case .revertHunk(_, _, _, let change):
            return "\(change.name) volta ao que era neste trecho. Esta ação é definitiva: o Git não guarda uma cópia do que for revertido."
        case .removeConflict:
            return "O arquivo sai do disco e a remoção fica preparada. Edições que não estão em nenhum commit se perdem."
        case .cherryPick(let commit):
            return "“\(commit.subject)”\n\nO Git cria na branch atual um commit novo com as mesmas mudanças." + Self.mergeNote(commit)
        case .revert(let commit):
            return "“\(commit.subject)”\n\nO Git cria um commit novo que desfaz essas mudanças. O histórico não é apagado." + Self.mergeNote(commit)
        case .prepareAndCommit(let changes, _):
            return changes.count == 1 ? "Preparar \(changes[0].name) e fazer commit?" : "Preparar os \(changes.count) arquivos e fazer commit?"
        case .dropStash(let stash):
            return "“\(stash.message)” deixa de existir. Esta ação é definitiva."
        case .undoCommit:
            return "A branch volta ao commit anterior. Os arquivos continuam como estão e as alterações do commit ficam preparadas."
        case .abort:
            return "O Git tentará restaurar o estado anterior à operação. As resoluções em andamento serão descartadas."
        }
    }

    var actionLabel: String {
        switch kind {
        case .discard: "Descartar"
        case .closeEdited: "Fechar sem salvar"
        case .revertHunk: "Reverter"
        case .removeConflict: "Remover"
        case .cherryPick: "Fazer cherry-pick"
        case .revert: "Criar commit de reversão"
        case .prepareAndCommit: "Preparar tudo e fazer commit"
        case .dropStash: "Excluir"
        case .undoCommit: "Desfazer commit"
        case .abort: "Abortar"
        }
    }

    var isDestructive: Bool {
        switch kind {
        case .prepareAndCommit, .cherryPick, .revert: false
        default: true
        }
    }

    private static func mergeNote(_ commit: GitCommit) -> String {
        commit.isMerge ? "\n\nÉ um merge: valem as mudanças em relação ao primeiro pai." : ""
    }
}

enum GitSheet: Identifiable {
    case branches, newStash, clone
    case stashes, worktrees, remotes
    case compare(GitReference)
    case merge(source: String)
    case shortcuts
    case fileHistory(path: String)

    var id: String {
        switch self {
        case .branches: "branches"
        case .newStash: "newStash"
        case .clone: "clone"
        case .stashes: "stashes"
        case .worktrees: "worktrees"
        case .remotes: "remotes"
        case .compare(let reference): "compare:" + reference.id
        case .merge(let source): "merge:" + source
        case .shortcuts: "shortcuts"
        case .fileHistory(let path): "history:" + path
        }
    }
}

enum GitSection: Hashable { case group(GitChangeGroup), stashes, graph }

/// Escolhas de exibição da tela do Git. Valem enquanto o app está aberto.
@MainActor
@Observable
final class GitScreenModel {
    var showsTree = false
    var query = ""
    var filter = GitChangeFilter.all
    var collapsedSections: Set<GitSection> = [.stashes]
    var collapsedFolders: Set<String> = []
    var isSidebarHidden = false
    /// O commit foi pedido sem mensagem: a caixa destaca o aviso até a pessoa digitar.
    var isMessageMissing = false
    /// O grafo mostra todas as branches ou só a atual.
    var showsAllBranches = true
    var isSplit = true
    var wrapsLines = false
    var showsBlame = false
    /// Muda por `GitController.setIgnoresWhitespace`, que consulta o diff de novo.
    var ignoresWhitespace = false
    /// Bloco marcado no diff.
    var currentHunk = 0
    /// Cresce quando a pessoa abre uma aba, para o teclado ir ao diff.
    var focusRequest = 0
    var confirmation: GitConfirmation?
    var sheet: GitSheet?
    private var amending: Set<String> = []
    private var width = Size.scmSidebarWidth
    private var share: CGFloat = 0.55

    var sidebarWidth: CGFloat {
        get { width }
        set { width = Self.clamped(newValue) }
    }

    /// Parte da altura que as versões ocupam no conflito; o resto é do resultado.
    var mergeShare: CGFloat {
        get { share }
        set { share = Self.clampedMerge(newValue) }
    }

    static func clampedMerge(_ share: CGFloat) -> CGFloat { min(max(share, 0.2), 0.8) }
    static func clamped(_ width: CGFloat) -> CGFloat { min(max(width, Size.scmSidebarMinWidth), Size.scmSidebarMaxWidth) }

    func isAmending(_ root: String) -> Bool { amending.contains(root) }

    func setAmending(_ value: Bool, at root: String) {
        if value { amending.insert(root) } else { amending.remove(root) }
        isMessageMissing = false
    }

    /// O filtro escolhido, ou Todos quando ele deixou de existir.
    func activeFilter(in status: GitStatus) -> GitChangeFilter {
        GitChangeFilter.available(in: status).contains(filter) ? filter : .all
    }

    func toggle(_ section: GitSection) {
        if collapsedSections.remove(section) == nil { collapsedSections.insert(section) }
    }

    func toggleFolder(_ id: String) {
        if collapsedFolders.remove(id) == nil { collapsedFolders.insert(id) }
    }

    /// Outro repositório: a busca e o filtro eram do anterior.
    func resetFilters() {
        query = ""
        filter = .all
    }
}
