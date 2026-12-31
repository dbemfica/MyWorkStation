import SwiftUI
import Domain

/// Stashes na barra lateral. Clicar aplica e mantém; os botões aplicam e removem ou excluem.
struct GitStashSection: View {
    @Environment(AppModel.self) private var model
    let root: String

    var body: some View {
        let git = model.git
        let screen = git.screen
        let details = git.details[root]
        let stashes = details?.stashes ?? []
        let isCollapsed = screen.collapsedSections.contains(.stashes)
        GitSectionHeader(title: UIText(.gitStashes), count: stashes.count, isCollapsed: isCollapsed, toggle: { screen.toggle(.stashes) }) {
            GitRowButton(symbol: "plus", label: UIText(.gitStashMenu)) { screen.sheet = .newStash }
        }
        if !isCollapsed {
            if stashes.isEmpty { GitEmptyLine(text: UIText(.gitNoStashes)) }
            ForEach(stashes) { stash in
                GitStashRow(root: root, stash: stash, date: details?.stashDates[stash.commit])
            }
        }
    }
}

private struct GitStashRow: View {
    @Environment(AppModel.self) private var model
    let root: String
    let stash: GitStash
    let date: Date?
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: Size.space2) {
            Button { run(.apply(stash, remove: false)) } label: {
                HStack(spacing: Size.space2) {
                    Image(systemName: "archivebox").font(.system(size: 12)).foregroundStyle(Palette.info).frame(width: 16)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(stash.message).type(Typo.metadata).foregroundStyle(Palette.text).lineLimit(1)
                        Text(UIText.joined([.verbatim(stash.id), date.map(GitDates.relative)]))
                            .type(Typo.caption).foregroundStyle(Palette.textTertiary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .clickableCursor()
            .buttonStyle(.plain)
            .accessibilityLabel(UIText(.gitApplyStashNamed(message: stash.message)))
            GitRowButton(symbol: "tray.and.arrow.up", label: UIText(.gitApplyAndRemove)) { run(.apply(stash, remove: true)) }
            GitRowButton(symbol: "trash", label: UIText(.gitDeleteStashMenu), action: drop)
        }
        .disabled(model.git.busy.contains(root))
        .padding(.leading, 18)
        .padding(.trailing, Size.space2)
        .frame(height: 40)
        .background(isHovering ? Palette.hover : .clear)
        .onHover { isHovering = $0 }
        .help(UIText(.gitApplyAndKeep(message: stash.message)))
        .contextMenu {
            Button(UIText(.gitApply)) { run(.apply(stash, remove: false)) }
            Button(UIText(.gitApplyAndRemove)) { run(.apply(stash, remove: true)) }
            Button(UIText(.gitViewContentMenu)) { model.git.screen.sheet = .stashes }
            Divider()
            Button(UIText(.gitDeleteMenu), role: .destructive, action: drop)
        }
    }

    private func run(_ action: GitStashAction) { Task { await model.git.updateStash(action, at: root) } }

    private func drop() { model.git.screen.confirmation = GitConfirmation(root: root, kind: .dropStash(stash)) }
}

struct GitNewStashView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let root: String
    @State private var message = ""
    @State private var includesUntracked = true

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space4) {
            SectionTitle(text: UIText(.gitStashTitle))
            Text(UIText(.gitStashHint))
                .type(Typo.body).foregroundStyle(Palette.textSecondary)
            LabeledField(label: UIText(.gitOptionalMessage), placeholder: UIText(.gitStashPlaceholder), text: $message, onCommit: save)
            Toggle(UIText(.gitIncludeUntracked), isOn: $includesUntracked).clickableCursor().type(Typo.body)
            HStack {
                Spacer()
                Button(UIText(.commonCancel), role: .cancel) { dismiss() }.buttonStyle(WSButtonStyle()).keyboardShortcut(.cancelAction)
                Button(UIText(.gitStashAction), action: save).buttonStyle(WSButtonStyle(variant: .primary))
                    .disabled(model.git.busy.contains(root))
            }
        }
        .padding(Size.space5)
        .frame(width: 440)
        .background(Palette.surface)
    }

    private func save() {
        dismiss()
        Task { await model.git.updateStash(.save(message, includeUntracked: includesUntracked), at: root) }
    }
}

enum GitDates {
    /// "há 2 h": curto, para caber ao lado do nome.
    static func relative(_ date: Date) -> UIText {
        guard date.timeIntervalSinceNow < -60 else { return UIText(.gitJustNow) }
        return .formatted { date.formatted(.relative(presentation: .numeric, unitsStyle: .narrow).locale($0)) }
    }
}
