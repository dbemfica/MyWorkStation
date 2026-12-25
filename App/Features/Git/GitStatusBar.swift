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
            item("arrow.triangle.branch", status.map { $0.branch == "(detached)" ? "HEAD destacado" : $0.branch } ?? "—",
                 help: "Trocar ou criar branch (⌘⇧B)", color: Palette.accent) { git.screen.sheet = .branches }
                .keyboardShortcut("b", modifiers: [.command, .shift])
                .accessibilityLabel("Trocar branch")
                .accessibilityValue(status?.branch ?? "")
            if let status, status.upstream != nil {
                item("arrow.triangle.2.circlepath", "↓\(status.behind) ↑\(status.ahead)", help: "Sincronizar com o remoto") {
                    Task { await git.synchronize(root) }
                }
                .disabled(git.busy.contains(root) || git.activeOperation != nil)
            }
            if let offer = git.mergeOffer(at: root) {
                item("arrow.triangle.merge", "\(offer.commits) para a \(offer.destination)", help: offer.actionLabel, color: Palette.accent) {
                    git.screen.sheet = .merge(source: offer.source)
                }
                .disabled(git.busy.contains(root))
            }
            if let first = conflicts.first {
                item("exclamationmark.triangle", conflicts.count == 1 ? "1 conflito" : "\(conflicts.count) conflitos",
                     help: "Ir para o primeiro conflito", color: Palette.error) { Task { await git.select(first, at: root) } }
            }
            if let count = details?.stashes.count, count > 0 {
                item("archivebox", count == 1 ? "1 stash" : "\(count) stashes", help: "Mostrar stashes") {
                    git.screen.isSidebarHidden = false
                    git.screen.filter = .all
                    git.screen.collapsedSections.remove(.stashes)
                }
            }
            Spacer(minLength: Size.space2)
            HStack(spacing: Size.space4) {
                Text((root as NSString).abbreviatingWithTildeInPath).truncationMode(.head).help(root)
                if let date = details?.lastFetch { Text("Fetch \(GitDates.relative(date))").fixedSize() }
                if let ending = git.lineEnding { Text(title(ending)).fixedSize() }
            }
            .lineLimit(1)
            item("keyboard", "?", help: "Atalhos do Git (?)") { git.screen.sheet = .shortcuts }
                .accessibilityLabel("Atalhos do Git")
        }
        .type(Typo.caption)
        .foregroundStyle(Palette.textSecondary)
        .padding(.horizontal, Size.space2)
        .frame(height: Size.scmStatusBarHeight)
        .background(Palette.rail)
        .overlay(alignment: .top) { Rectangle().fill(Palette.separator).frame(height: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Barra de status do Git")
    }

    private func item(_ symbol: String, _ text: String, help: String, color: Color = Palette.textSecondary,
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

    private func title(_ ending: GitLineEnding) -> String {
        switch ending {
        case .lf: "LF"
        case .crlf: "CRLF"
        case .mixed: "LF e CRLF"
        }
    }
}
