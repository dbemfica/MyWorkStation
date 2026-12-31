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

    var title: UIText {
        switch kind {
        case .discard(let changes):
            changes.count == 1 ? UIText(.gitDiscardChangesIn(name: changes[0].name)) : UIText(.gitDiscardMany(count: changes.count))
        case .closeEdited(let change): UIText(.gitCloseUnsaved(name: change.name))
        case .revertHunk(_, let lines, _, _): lines.isEmpty ? UIText(.gitRevertThisHunk) : UIText(.gitRevertSelectedLines)
        case .removeConflict(let change, _): UIText(.gitRemoveNamed(name: change.name))
        case .cherryPick(let commit): UIText(.gitApplyCommitHere(shortID: commit.shortID))
        case .revert(let commit): UIText(.gitRevertCommitNamed(shortID: commit.shortID))
        case .prepareAndCommit: UIText(.gitNothingStagedTitle)
        case .dropStash: UIText(.gitDeleteStashTitle)
        case .undoCommit: UIText(.gitUndoLastTitle)
        case .abort(let operation): UIText(.gitAbortNamed(rawValue: operation.rawValue))
        }
    }

    var message: UIText {
        switch kind {
        case .discard(let changes):
            let new = changes.count { $0.code == "?" }
            return .joined([UIText(.gitDiscardPermanent), new == 0 ? nil : UIText(.gitUntrackedErased(count: new))], separator: "\n\n")
        case .closeEdited: return UIText(.gitUnsavedLost)
        case .revertHunk(_, _, _, let change):
            return UIText(.gitRevertHunkMessage(name: change.name))
        case .removeConflict:
            return UIText(.gitRemoveConflictMessage)
        case .cherryPick(let commit):
            return Self.noting(commit, UIText(.gitCherryPickMessage(subject: commit.subject)))
        case .revert(let commit):
            return Self.noting(commit, UIText(.gitRevertMessage(subject: commit.subject)))
        case .prepareAndCommit(let changes, _):
            return changes.count == 1 ? UIText(.gitStageAndCommitOne(name: changes[0].name)) : UIText(.gitStageAndCommitMany(changesCount: "\(changes.count)"))
        case .dropStash(let stash):
            return UIText(.gitDropStashMessage(message: stash.message))
        case .undoCommit:
            return UIText(.gitUndoCommitMessage)
        case .abort:
            return UIText(.gitAbortMessage)
        }
    }

    var actionLabel: UIText {
        switch kind {
        case .discard: UIText(.gitDiscard)
        case .closeEdited: UIText(.gitCloseWithoutSaving)
        case .revertHunk: UIText(.gitRevert)
        case .removeConflict: UIText(.gitRemove)
        case .cherryPick: UIText(.gitCherryPick)
        case .revert: UIText(.gitCreateRevertCommit)
        case .prepareAndCommit: UIText(.gitStageAllAndCommit)
        case .dropStash: UIText(.gitDelete)
        case .undoCommit: UIText(.gitUndoCommit)
        case .abort: UIText(.gitAbort)
        }
    }

    var isDestructive: Bool {
        switch kind {
        case .prepareAndCommit, .cherryPick, .revert: false
        default: true
        }
    }

    private static func noting(_ commit: GitCommit, _ text: UIText) -> UIText {
        .joined([text, commit.isMerge ? UIText(.gitIsMergeNote) : nil], separator: "\n\n")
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
