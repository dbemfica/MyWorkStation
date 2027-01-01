import SwiftUI
import Domain

/// Conteúdo da aba selecionada: cabeçalho, opções e diff do arquivo ou do commit.
struct GitEditor: View {
    @Environment(AppModel.self) private var model
    let root: String
    let item: GitTabs.Item
    @State private var prepared: (item: GitTabs.Item.ID, document: GitDiffDocument)?
    @State private var blame: (item: GitTabs.Item.ID, value: GitBlame)?
    @State private var blameFailure: AppText?
    @State private var width: CGFloat = 1000

    private var git: GitController { model.git }
    private var screen: GitScreenModel { model.git.screen }

    private struct DiffRequest: Equatable { let item: GitTabs.Item.ID; let patch: String?; let isSaved: Bool }
    private struct BlameRequest: Equatable { let item: GitTabs.Item.ID; let patch: String?; let isOn: Bool }

    private var change: GitChange? { if case .change(let change) = item { change } else { nil } }
    private var path: String {
        switch item {
        case .change(let change): change.path
        case .revision(let revision): revision.file?.path ?? ""
        }
    }
    private var session: GitDiffEditSession? { change.flatMap { git.editSession($0, at: root) } }
    private var isDirty: Bool { session?.isDirty == true }
    /// Com edição pendente, vale o diff em que ela começou, até o novo ficar pronto.
    private var document: GitDiffDocument? {
        if allowsEditing, let session, session.isDirty { return session.document }
        return prepared?.item == item.id ? prepared?.document : nil
    }
    private var allowsEditing: Bool {
        guard let change, change.group == .pending, change.code != "D", change.code != "T" else { return false }
        return isSplit && !screen.ignoresWhitespace
    }
    private var allowsBlame: Bool { change.map { $0.group != .conflict } ?? false }
    private var showsBlame: Bool { screen.showsBlame && allowsBlame }
    private var fitsSplit: Bool { width >= 560 }
    private var isSplit: Bool { screen.isSplit && fitsSplit && !showsBlame }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Palette.separator)
            options
            Divider().overlay(Palette.separator)
            if let blameFailure, showsBlame { InlineNotice(tone: .error, title: UIText(blameFailure)).padding(Size.space3) }
            // Clicar no diff devolve o teclado a ele, por exemplo depois de escrever a mensagem.
            content.simultaneousGesture(TapGesture().onEnded {
                // O editor do lado direito fica com o teclado de quem clicou nele.
                if !(NSApp.keyWindow?.firstResponder is GitDiffTextView) { screen.focusRequest += 1 }
            })
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .background { GitKeyCatcher(request: screen.focusRequest) { handle($0) }.accessibilityHidden(true) }
        .task(id: DiffRequest(item: item.id, patch: git.diff, isSaved: session?.phase == .saved)) {
            guard let patch = git.diff else { return }
            let id = item.id
            let document = await GitDiffDocument.prepare(patch, path: path)
            guard !Task.isCancelled else { return }
            prepared = (id, document)
            if let change { git.finishSavedEdit(change, at: root) }
            if screen.currentHunk >= document.hunks.count { screen.currentHunk = max(0, document.hunks.count - 1) }
        }
        .task(id: BlameRequest(item: item.id, patch: git.diff, isOn: showsBlame)) { await loadBlame() }
    }

    private func loadBlame() async {
        guard showsBlame, let change, git.diff != nil else { return }
        let id = item.id
        do {
            let loaded = try await git.blame(change, at: root)
            guard !Task.isCancelled else { return }
            blame = (id, loaded)
            blameFailure = nil
        } catch {
            guard !Task.isCancelled else { return }
            blame = nil
            blameFailure = WorkspaceErrorText.describe(error)
        }
    }

    // MARK: - Teclado

    /// Letras soltas só chegam aqui com o foco nesta área, que não tem campos de texto.
    private func handle(_ letter: String) -> Bool {
        switch letter {
        case "j": step(1)
        case "k": step(-1)
        case "v": toggleSplit()
        case "b" where allowsBlame: screen.showsBlame.toggle()
        case "?": screen.sheet = .shortcuts
        default: return false
        }
        return true
    }

    private func step(_ offset: Int) {
        guard let count = document?.hunks.count, count > 0 else { return }
        screen.currentHunk = min(max(screen.currentHunk + offset, 0), count - 1)
    }

    private func toggleSplit() {
        guard fitsSplit else { return }
        // Com a autoria ligada o diff já está em linha: pedir lado a lado a desliga.
        if showsBlame { screen.showsBlame = false; screen.isSplit = true } else { screen.isSplit.toggle() }
    }

    // MARK: - Cabeçalho

    private var header: some View {
        HStack(spacing: Size.space2) {
            switch item {
            case .change(let change): changeTitle(change)
            case .revision(let revision): revisionTitle(revision)
            }
            if let totals = document?.totals { GitTotalsText(totals: totals) }
            Spacer(minLength: Size.space2)
            if let change { fileActions(change) }
        }
        .padding(.horizontal, Size.space3)
        .frame(height: 40)
    }

    @ViewBuilder private func changeTitle(_ change: GitChange) -> some View {
        ViewThatFits(in: .horizontal) {
            Text(change.originalPath.map { "\($0) → \(change.path)" } ?? change.path)
            Text(change.path)
            Text(change.name)
        }
        .font(.system(size: 12, design: .monospaced)).foregroundStyle(Palette.text)
        .lineLimit(1).truncationMode(.middle)
        .help(change.originalPath.map { UIText(.gitPreviousPath(value: $0)) } ?? .verbatim(change.path))
        // Na largura mínima o nome importa mais; o estado já está na aba.
        if width >= 520 {
            Text(change.stateName).type(Typo.caption).foregroundStyle(change.stateColor).fixedSize()
                .padding(.horizontal, 6).frame(height: 18)
                .background(Capsule().fill(change.stateColor.opacity(0.14)))
        }
    }

    private func revisionTitle(_ revision: GitRevision) -> some View {
        HStack(spacing: Size.space2) {
            Button(revision.commit.shortID) {
                let commit = GitRevision(commit: revision.commit, author: revision.author, date: revision.date)
                Task { await git.show(.revision(commit), at: root) }
            }
            .clickableCursor()
            .font(.system(size: 12, design: .monospaced))
            .buttonStyle(GitSmallButtonStyle(color: Palette.accent, height: 22))
            .help(UIText(.gitOpenCommit))
            .accessibilityLabel(UIText(.gitOpenCommitNamed(shortID: revision.commit.shortID)))
            Text(revision.commit.subject).type(Typo.label).foregroundStyle(Palette.text).lineLimit(1)
            Text(UIText.joined([.verbatim(revision.author), GitDates.relative(revision.date)])).type(Typo.metadata).foregroundStyle(Palette.textSecondary).lineLimit(1)
        }
        .help(path)
    }

    private func fileActions(_ change: GitChange) -> some View {
        Group {
            switch change.group {
            // Conflitos abrem em `GitMergeView`.
            case .conflict: EmptyView()
            case .staged:
                Button(UIText(.gitUnstageShort)) { Task { await git.changePreparation([change], group: .staged, at: root) } }.clickableCursor().buttonStyle(GitSmallButtonStyle())
            case .pending where isDirty:
                Button(UIText(.gitDiscardEdit)) { git.discardEdit(change, at: root) }
                    .clickableCursor()
                    .buttonStyle(GitSmallButtonStyle(color: Palette.error))
                    .help(UIText(.gitDiscardEditHelp))
                Button(UIText(.panelSave)) { Task { await git.saveEdit(change, at: root) } }
                    .clickableCursor()
                    .buttonStyle(GitSmallButtonStyle(color: Palette.accent))
                    .keyboardShortcut("s", modifiers: .command)
                    .help(UIText(.gitSaveHelp))
            case .pending:
                Button(UIText(.gitDiscardMenu)) { screen.confirmation = GitConfirmation(root: root, kind: .discard([change])) }
                    .clickableCursor()
                    .buttonStyle(GitSmallButtonStyle(color: Palette.error))
                Button(UIText(.gitStage)) { Task { await git.changePreparation([change], group: .pending, at: root) } }.clickableCursor().buttonStyle(GitSmallButtonStyle())
            }
        }
        .disabled(git.busy.contains(root))
    }

    // MARK: - Opções

    private var options: some View {
        let count = document?.hunks.count ?? 0
        let isWide = width >= 760
        return HStack(spacing: Size.space1) {
            GitToolButton(symbol: "rectangle.split.2x1", title: UIText(.gitSideBySide), help: UIText(.gitSideBySideHelp), isOn: isSplit, showsTitle: isWide) {
                screen.showsBlame = false
                screen.isSplit = true
            }
            .disabled(!fitsSplit)
            GitToolButton(symbol: "text.alignleft", title: UIText(.gitInline), help: UIText(.gitInlineHelp), isOn: !isSplit, showsTitle: isWide) { screen.isSplit = false }
            Rectangle().fill(Palette.separator).frame(width: 1, height: 16).padding(.horizontal, Size.space1)
            GitToolButton(symbol: "chevron.up", title: UIText(.gitPreviousHunk), help: UIText(.gitPreviousHunkHelp)) { step(-1) }
                .disabled(screen.currentHunk == 0 || count == 0)
            Text(count == 0 ? "0 / 0" : "\(screen.currentHunk + 1) / \(count)").type(Typo.caption).monospacedDigit()
                .foregroundStyle(Palette.textSecondary).fixedSize()
                .accessibilityLabel(UIText(.gitHunkOf(index: "\(count == 0 ? 0 : screen.currentHunk + 1)", hunksCount: "\(count)")))
            GitToolButton(symbol: "chevron.down", title: UIText(.gitNextHunk), help: UIText(.gitNextHunkHelp)) { step(1) }
                .disabled(screen.currentHunk >= count - 1)
            Rectangle().fill(Palette.separator).frame(width: 1, height: 16).padding(.horizontal, Size.space1)
            GitToolButton(symbol: "text.append", title: UIText(.gitWrapLines), help: isSplit ? UIText(.gitAlwaysWraps) : UIText(.gitWrapLongLines),
                          isOn: isSplit || screen.wrapsLines, showsTitle: isWide) {
                screen.wrapsLines.toggle()
            }
            .disabled(isSplit)
            if change != nil {
                GitToolButton(symbol: "space", title: UIText(.gitIgnoreSpaces), help: UIText(.gitIgnoreSpacesHelp),
                              isOn: screen.ignoresWhitespace, showsTitle: isWide) {
                    Task { await git.setIgnoresWhitespace(!screen.ignoresWhitespace) }
                }
            }
            if allowsBlame {
                GitToolButton(symbol: "person.text.rectangle", title: UIText(.gitAuthorship), help: UIText(.gitAuthorshipHelp), isOn: screen.showsBlame, showsTitle: isWide) {
                    screen.showsBlame.toggle()
                }
            }
            Spacer(minLength: 0)
            GitToolButton(symbol: "clock.arrow.circlepath", title: UIText(.gitHistory), help: UIText(.gitFileHistory), showsTitle: isWide) {
                screen.sheet = .fileHistory(path: path)
            }
        }
        .padding(.horizontal, Size.space2)
        .frame(height: 34)
        .background(Palette.sidebar)
    }

    // MARK: - Diff

    @ViewBuilder private var content: some View {
        if let document {
            if document.isTooLarge { message(UIText(.gitDiffTooLarge)) }
            else if document.isBinary { message(UIText(.gitBinaryFile)) }
            else if document.hunks.isEmpty {
                if document.patch.isEmpty {
                    message(screen.ignoresWhitespace && change != nil ? UIText(.gitOnlySpaceDifferences) : UIText(.githubNoTextDifference))
                } else {
                    ScrollView([.horizontal, .vertical]) {
                        Text(document.patch).font(.system(size: 12, design: .monospaced)).textSelection(.enabled).padding(Size.space3)
                    }
                    .defaultScrollAnchor(.topLeading)
                }
            } else {
                GitDiffTable(document: document, isSplit: isSplit, sides: sides,
                             blame: showsBlame && blame?.item == item.id ? blame?.value : nil, actions: actions(document), editing: editing(document))
            }
        } else if git.error == nil {
            ProgressView(UIText(.gitLoadingDifferences)).controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else { Spacer() }
    }

    private func message(_ text: UIText) -> some View {
        EmptyState(message: text).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var sides: (old: UIText, new: UIText) {
        switch item {
        case .change(let change): change.group == .staged ? (UIText(.gitLastCommitHead), UIText(.gitSideStaged)) : (UIText(.gitSideIndex), UIText(.gitSideLocal))
        case .revision: (UIText(.gitSideBeforeCommit), UIText(.gitSideThisCommit))
        }
    }

    private func editing(_ document: GitDiffDocument) -> GitDiffTable.Editing? {
        guard allowsEditing, let change else { return nil }
        let git = git, root = root, screen = screen
        return GitDiffTable.Editing(
            isEnabled: !git.busy.contains(root) && session?.phase != .saved, revision: git.editRevision,
            text: { git.editSession(change, at: root)?.texts[$0] ?? document.hunks[$0].source.newText },
            change: { git.edit(change, hunk: $0, text: $1, of: document, at: root) },
            onLetter: handle, onEscape: { screen.focusRequest += 1 })
    }

    /// O Git só aplica trechos de um arquivo modificado; novo, excluído ou renomeado usa a ação do arquivo inteiro.
    private func actions(_ document: GitDiffDocument) -> GitDiffTable.Actions? {
        guard let change, change.code == "M", change.group != .conflict, change.originalPath == nil,
              !isDirty, !screen.ignoresWhitespace, !git.busy.contains(root) else { return nil }
        let patch = document.patch
        let revert: (Int, Set<Int>) -> Void = { index, lines in
            screen.confirmation = GitConfirmation(root: root, kind: .revertHunk(index, lines: lines, patch: patch, change: change))
        }
        return GitDiffTable.Actions(isStaged: change.group == .staged, apply: { index, lines in
            Task { await git.applyHunk(index, lines: lines, patch: patch, change: change, at: root) }
        }, revert: change.group == .staged ? nil : revert)
    }
}

/// Opção da barra do diff; `isOn` marca as que estão ligadas.
struct GitToolButton: View {
    let symbol: String
    let title: UIText
    let help: UIText
    let isOn: Bool
    let showsTitle: Bool
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    init(symbol: String, title: UIText, help: UIText, isOn: Bool = false, showsTitle: Bool = false, action: @escaping () -> Void) {
        self.symbol = symbol
        self.title = title
        self.help = help
        self.isOn = isOn
        self.showsTitle = showsTitle
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: Size.space1) {
                Image(systemName: symbol).font(.system(size: 12))
                if showsTitle { Text(title).type(Typo.caption).fixedSize() }
            }
            .foregroundStyle(isOn ? Palette.accent : Palette.textSecondary)
            .padding(.horizontal, 6)
            .frame(minWidth: 24, minHeight: 24)
            .background(RoundedRectangle(cornerRadius: Size.radiusControl).fill(isOn ? Palette.selection : .clear))
            .contentShape(Rectangle())
        }
        .clickableCursor()
        .buttonStyle(PressFeedbackStyle())
        .focusRing()
        .opacity(isEnabled ? 1 : 0.4)
        .help(help)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
