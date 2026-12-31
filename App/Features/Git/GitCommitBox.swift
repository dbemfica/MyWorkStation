import SwiftUI
import Domain

/// Mensagem e botão de commit. Só esta view lê o rascunho: digitar não refaz a lista de arquivos.
struct GitCommitBox: View {
    @Environment(AppModel.self) private var model
    let root: String
    @FocusState private var isFocused: Bool

    private var git: GitController { model.git }
    private var screen: GitScreenModel { model.git.screen }

    var body: some View {
        let status = git.statuses[root]
        let staged = status?.changes.count { $0.group == .staged } ?? 0
        VStack(alignment: .leading, spacing: Size.space2) {
            editor
            commitButton(staged: staged)
            hint(status, staged: staged)
        }
        .padding(.horizontal, Size.space3)
        .padding(.top, Size.space1)
        .padding(.bottom, Size.space3)
        .onChange(of: screen.isMessageMissing) { _, isMissing in if isMissing { isFocused = true } }
    }

    private var editor: some View {
        @Bindable var git = git
        let message = GitCommitMessage(git.draft)
        return VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                if git.draft.isEmpty {
                    Text(screen.isAmending(root) ? UIText(.gitEmptyKeepsMessage) : UIText(.gitMessagePlaceholder))
                        .type(Typo.body)
                        .foregroundStyle(Palette.textTertiary)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                TextEditor(text: $git.draft)
                    .font(Typo.body.font)
                    .foregroundStyle(Palette.text)
                    .scrollContentBackground(.hidden)
                    .focused($isFocused)
                    .accessibilityLabel(UIText(.gitCommitMessage))
                    .onChange(of: git.draft) { if screen.isMessageMissing { screen.isMessageMissing = false } }
            }
            .frame(height: 52)
            HStack {
                if screen.isAmending(root) { amendTag }
                Spacer(minLength: 0)
                Text("\(message.subjectLength) / \(GitCommitMessage.subjectLimit)")
                    .type(Typo.caption).monospacedDigit()
                    .foregroundStyle(message.isSubjectTooLong ? Palette.warning : Palette.textTertiary)
                    .help(message.isSubjectTooLong ? UIText(.gitSubjectTooLong) : UIText(.gitSubjectLength))
                    .accessibilityLabel(UIText(.gitSubjectLengthSpoken(subjectLength: "\(message.subjectLength)")))
            }
            .frame(height: 18)
        }
        .padding(Size.space2)
        .gitField(border: screen.isMessageMissing ? Palette.error : isFocused ? Palette.focus : Palette.componentBorder)
    }

    private var amendTag: some View {
        HStack(spacing: Size.space1) {
            Text(UIText(.gitAmendingCommit(shortID: git.details[root]?.head?.shortID ?? "")))
            Button(UIText(.gitCancelAmend), systemImage: "xmark") { screen.setAmending(false, at: root) }
                .clickableCursor()
                .labelStyle(.iconOnly)
                .buttonStyle(PressFeedbackStyle())
                .font(.system(size: 9, weight: .bold))
        }
        .type(Typo.caption)
        .foregroundStyle(Palette.warning)
        .padding(.horizontal, Size.space2)
        .frame(height: 18)
        .background(Capsule().fill(Palette.warningSurface))
    }

    private func commitButton(staged: Int) -> some View {
        let isDisabled = git.busy.contains(root) || git.activeOperation != nil
        let title = screen.isAmending(root) ? UIText(.gitAmendCommit) : staged > 0 ? UIText(.gitCommitCount(staged: "\(staged)")) : UIText(.gitCommit)
        return HStack(spacing: 0) {
            Button { Task { await git.requestCommit() } } label: {
                Label(title, systemImage: "checkmark").labelStyle(WSLabelStyle())
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .clickableCursor()
            .buttonStyle(PressFeedbackStyle())
            .keyboardShortcut(isFocused ? KeyboardShortcut(.return, modifiers: .command) : nil)
            .help(UIText(.gitCommitHelp))
            Rectangle().fill(Palette.onAccent.opacity(0.25)).frame(width: 1)
            Menu {
                Button(UIText(.gitCommit)) { Task { await git.requestCommit() } }
                Button(UIText(.gitCommitAndPush)) { Task { await git.requestCommit(then: .push) } }
                Button(UIText(.gitCommitAndSync)) { Task { await git.requestCommit(then: .synchronize) } }
                Divider()
                Button(UIText(.gitAmendLast)) { screen.setAmending(true, at: root) }.disabled(git.details[root]?.head == nil)
                Button(UIText(.gitStashMenu)) { screen.sheet = .newStash }
            } label: {
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Palette.onAccent)
                    .frame(width: 30)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .clickableCursor()
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityLabel(UIText(.gitCommitOptions))
        }
        .type(Typo.label)
        .foregroundStyle(Palette.onAccent)
        .frame(height: Size.controlMinHeight)
        .background(Palette.accent, in: RoundedRectangle(cornerRadius: Size.radiusControl))
        .opacity(isDisabled ? 0.48 : 1)
        .disabled(isDisabled)
    }

    private func hint(_ status: GitStatus?, staged: Int) -> some View {
        let conflicts = status?.changes.count { $0.group == .conflict } ?? 0
        let text: UIText
        var isError = false
        if screen.isMessageMissing {
            text = UIText(.gitMessageMissing)
            isError = true
        } else if conflicts > 0 {
            text = UIText(.gitConflictsBeforeCommit(count: conflicts))
            isError = true
        } else if let operation = git.activeOperation {
            text = UIText(.gitFinishOperation(rawValue: operation.rawValue))
        } else if staged > 0 {
            let branch: UIText = status?.branch == "(detached)" ? UIText(.gitDetachedHead) : .verbatim(status?.branch ?? "")
            text = UIText { text in .gitStagedIn(count: staged, branch: text(branch)) }
        } else if status?.changes.isEmpty == false {
            text = UIText(.gitNothingStaged)
        } else {
            text = UIText(.gitCleanTreePeriod)
        }
        return Text(text).type(Typo.metadata).foregroundStyle(isError ? Palette.error : Palette.textSecondary)
            .lineLimit(2)
    }
}
