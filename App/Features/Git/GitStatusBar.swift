import SwiftUI
import Domain

/// Barra inferior: branch, sincronização, conflitos e stashes à esquerda; pasta, fetch e fim de linha à direita.
struct GitStatusBar: View {
    @Environment(AppModel.self) private var model
    let root: String

    var body: some View {
        let git = model.git
        let status = git.statuses[root]
        let details = git.details[root]
        let conflicts = status?.changes.filter { $0.group == .conflict } ?? []
        HStack(spacing: Size.space1) {
            item("arrow.triangle.branch", status.map { $0.branch == "(detached)" ? UIText(.gitDetachedHead) : .verbatim($0.branch) } ?? .verbatim("—"),
                 help: UIText(.gitSwitchBranchHelp), color: Palette.accent) { git.screen.sheet = .branches }
                .keyboardShortcut("b", modifiers: [.command, .shift])
                .accessibilityLabel(UIText(.gitSwitchBranch))
                .accessibilityValue(status?.branch ?? "")
            if let status, status.upstream != nil {
                item("arrow.triangle.2.circlepath", .verbatim("↓\(status.behind) ↑\(status.ahead)"), help: UIText(.gitSyncWithRemote)) {
                    Task { await git.synchronize(root) }
                }
                .disabled(git.busy.contains(root) || git.activeOperation != nil)
            }
            if let offer = git.mergeOffer(at: root) {
                item("arrow.triangle.merge", UIText(.gitCommitsTo(commits: "\(offer.commits)", destination: offer.destination)), help: offer.actionLabel, color: Palette.accent) {
                    git.screen.sheet = .merge(source: offer.source)
                }
                .disabled(git.busy.contains(root))
            }
            if let first = conflicts.first {
                item("exclamationmark.triangle", UIText(.gitConflictCount(count: conflicts.count)),
                     help: UIText(.gitGoToFirstConflict), color: Palette.error) { Task { await git.select(first, at: root) } }
            }
            if let count = details?.stashes.count, count > 0 {
                item("archivebox", UIText(.gitStashCount(count: count)), help: UIText(.gitShowStashes)) {
                    git.screen.isSidebarHidden = false
                    git.screen.filter = .all
                    git.screen.collapsedSections.remove(.stashes)
                }
            }
            Spacer(minLength: Size.space2)
            HStack(spacing: Size.space4) {
                Text((root as NSString).abbreviatingWithTildeInPath).truncationMode(.head).help(root)
                if let date = details?.lastFetch { Text(UIText { [relative = GitDates.relative(date)] text in .gitFetchedAgo(relative: text(relative)) }).fixedSize() }
                if let ending = git.lineEnding { Text(title(ending)).fixedSize() }
            }
            .lineLimit(1)
            item("keyboard", .verbatim("?"), help: UIText(.gitShortcutsKey)) { git.screen.sheet = .shortcuts }
                .accessibilityLabel(UIText(.gitShortcuts))
        }
        .type(Typo.caption)
        .foregroundStyle(Palette.textSecondary)
        .padding(.horizontal, Size.space2)
        .frame(height: Size.scmStatusBarHeight)
        .background(Palette.rail)
        .overlay(alignment: .top) { Rectangle().fill(Palette.separator).frame(height: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(UIText(.gitStatusBar))
    }

    private func item(_ symbol: String, _ text: UIText, help: UIText, color: Color = Palette.textSecondary,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Size.space1) {
                Image(systemName: symbol).font(.system(size: 10, weight: .semibold))
                Text(text).monospacedDigit().lineLimit(1).truncationMode(.middle)
            }
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .clickableCursor()
        .buttonStyle(PressFeedbackStyle())
        .focusRing(radius: 4)
        .help(help)
    }

    private func title(_ ending: GitLineEnding) -> UIText {
        switch ending {
        case .lf: .verbatim("LF")
        case .crlf: .verbatim("CRLF")
        case .mixed: UIText(.gitMixedEndings)
        }
    }
}
