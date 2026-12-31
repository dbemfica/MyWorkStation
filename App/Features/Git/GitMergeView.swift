import SwiftUI
import AppKit
import Domain

/// Conflito em três painéis: as duas versões em cima e o resultado editável embaixo.
struct GitMergeView: View {
    @Environment(AppModel.self) private var model
    let root: String
    let change: GitChange
    @State private var width: CGFloat = 1000
    /// Versão à vista quando não cabem as duas.
    @State private var shownSide = GitMergeSide.current

    private var git: GitController { model.git }
    private var session: GitMergeSession? { git.mergeSession(change, at: root) }
    private var names: GitMergeNames { GitMergeNames(isRebase: git.activeOperation == .rebase) }
    private var isBusy: Bool { git.busy.contains(root) }
    private var fitsBoth: Bool { width >= 560 }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Palette.separator)
            if let session { content(session) }
            else { loading }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task(id: change.id) { await git.openMerge(change, at: root) }
    }

    private var loading: some View {
        ProgressView(UIText(.gitLoadingVersions)).controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private func content(_ session: GitMergeSession) -> some View {
        if let failure = session.failure {
            InlineNotice(tone: .error, title: UIText(failure), detail: UIText(.gitResolveOutside)).padding(Size.space3)
            Spacer(minLength: 0)
        } else if session.isDeleted, let conflict = session.conflict {
            GitDeletedConflict(root: root, change: change, conflict: conflict, names: names)
        } else if let document = session.document {
            if session.freeText != nil { editedNotice(session) } else { progress(session) }
            Divider().overlay(Palette.separator)
            GitMergePanes(session: session, document: document, names: names, labels: origins,
                          sides: fitsBoth ? GitMergeSide.allCases : [shownSide])
            Divider().overlay(Palette.separator)
            legend
        } else { loading }
    }

    // MARK: - Cabeçalho

    private var header: some View {
        HStack(spacing: Size.space2) {
            ViewThatFits(in: .horizontal) {
                Text(change.path)
                Text(change.name)
            }
            .font(.system(size: 12, design: .monospaced)).foregroundStyle(Palette.text).lineLimit(1).truncationMode(.middle).help(change.path)
            if width >= 520 {
                Text(change.stateName).type(Typo.caption).foregroundStyle(change.stateColor).fixedSize()
                    .padding(.horizontal, 6).frame(height: 18)
                    .background(Capsule().fill(change.stateColor.opacity(0.14)))
            }
            Spacer(minLength: Size.space2)
            if let session, !session.isDeleted {
                Button(UIText(.gitRestart)) { Task { await git.reloadMerge(change, at: root) } }
                    .clickableCursor()
                    .buttonStyle(GitSmallButtonStyle())
                    .help(UIText(.gitRestartHelp))
                if session.document != nil {
                    Button(UIText(.gitApplyMerge)) { Task { await git.applyMerge(change, at: root) } }
                        .clickableCursor()
                        .buttonStyle(GitSmallButtonStyle(color: Palette.accent))
                        .disabled(session.result == nil)
                        .help(session.result == nil ? UIText(.gitDecideAll) : UIText(.gitApplyMergeHelp))
                }
            }
        }
        .disabled(isBusy)
        .padding(.horizontal, Size.space3)
        .frame(height: 40)
    }

    private func progress(_ session: GitMergeSession) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Size.space2) {
                summary(session)
                Spacer(minLength: Size.space3)
                changesMenu(session)
                ForEach(GitMergeSide.allCases, id: \.self) { side in
                    Button(UIText { [inline = names.inline(side)] text in .gitAcceptSide(inline: text(inline)) }) { session.merge?.accept(side) }.clickableCursor().buttonStyle(GitSmallButtonStyle())
                }
            }
            VStack(alignment: .leading, spacing: Size.space2) {
                summary(session)
                HStack(spacing: Size.space2) {
                    changesMenu(session)
                    Menu {
                        ForEach(GitMergeSide.allCases, id: \.self) { side in Button(names.title(side)) { session.merge?.accept(side) } }
                    } label: { menuLabel(UIText(.gitAcceptAll)) }
                    .clickableCursor()
                    .menuStyle(.button).buttonStyle(GitSmallButtonStyle())
                    Spacer(minLength: 0)
                }
                if !fitsBoth { sidePicker }
            }
        }
        .disabled(isBusy)
        .padding(.horizontal, Size.space3)
        .padding(.vertical, Size.space2)
        .background(session.merge?.isComplete == true ? Palette.successSurface : Palette.errorSurface)
    }

    private func summary(_ session: GitMergeSession) -> some View {
        let total = session.merge?.conflictCount ?? 0, resolved = session.merge?.resolvedConflicts ?? 0, pending = session.merge?.pendingChanges ?? 0
        let isComplete = session.merge?.isComplete == true
        let conflicts = UIText(total == 1 ? .gitConflictResolved(resolved: "\(resolved)") : .gitConflictsResolved(resolved: "\(resolved)", total: "\(total)"))
        let changes = pending == 0 ? nil : UIText(.gitPendingMutations(count: pending))
        return Label(UIText.joined([conflicts, changes]), systemImage: isComplete ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
            .type(Typo.metadata).foregroundStyle(isComplete ? Palette.success : Palette.error)
            .lineLimit(1).fixedSize()
    }

    private func changesMenu(_ session: GitMergeSession) -> some View {
        Menu {
            Button(UIText(.gitApplyAllChanges)) { session.merge?.applyChanges() }
            ForEach(GitMergeSide.allCases, id: \.self) { side in
                Button(UIText { [title = names.title(side)] text in .gitOnlyFrom(title: text(title)) }) { session.merge?.applyChanges(from: side) }
            }
        } label: { menuLabel(UIText(.gitApplyNoConflict)) }
        .clickableCursor()
        .menuStyle(.button).buttonStyle(GitSmallButtonStyle())
        .disabled(session.merge?.pendingChanges == 0)
        .help(UIText(.gitApplyNoConflictHelp))
    }

    private func menuLabel(_ title: UIText) -> some View {
        HStack(spacing: Size.space1) {
            Text(title)
            Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).accessibilityHidden(true)
        }
    }

    /// De onde vem cada lado. O Git escreve só "HEAD" para a branch atual.
    private var origins: (current: String, incoming: String)? {
        guard var labels = session?.conflict?.working.flatMap(GitConflict.labels) else { return nil }
        if labels.current == "HEAD", !names.isRebase, let branch = git.statuses[root]?.branch { labels.current = "HEAD (\(branch))" }
        return labels
    }

    private var sidePicker: some View {
        HStack(spacing: Size.space1) {
            ForEach(GitMergeSide.allCases, id: \.self) { side in
                GitToolButton(symbol: side == .current ? "person" : "arrow.down.to.line", title: names.title(side), help: UIText { [inline = names.inline(side)] text in .gitShowSide(inline: text(inline)) },
                              isOn: shownSide == side, showsTitle: true) { shownSide = side }
            }
        }
    }

    private func editedNotice(_ session: GitMergeSession) -> some View {
        let hasMarkers = session.result == nil
        return VStack(alignment: .leading, spacing: Size.space2) {
            InlineNotice(tone: .warning, title: UIText(.gitEditedOutside),
                         detail: hasMarkers ? UIText(.gitResultHasMarkers)
                             : UIText(.gitResultCurrentText)) {
                Button(UIText(.gitUseGitVersions)) { session.startFromGit() }.clickableCursor().buttonStyle(GitSmallButtonStyle())
            }
            if !fitsBoth { sidePicker }
        }
        .padding(Size.space2)
    }

    private var legend: some View {
        HStack(spacing: Size.space3) {
            ForEach([(UIText(.gitAddition), Palette.success), (UIText(.gitChange), Palette.info), (UIText(.gitConflict), Palette.error)], id: \.0) { name, color in
                HStack(spacing: Size.space1) {
                    RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8)
                    Text(name)
                }
                .fixedSize()
            }
            Spacer(minLength: 0)
            if width >= 760 { Text(UIText(.gitApplyBothHint)).lineLimit(1) }
        }
        .type(Typo.caption)
        .foregroundStyle(Palette.textSecondary)
        .padding(.horizontal, Size.space3)
        .frame(height: 26)
        .background(Palette.sidebar)
    }
}

/// Arquivo que um dos lados excluiu: a escolha é manter ou remover.
private struct GitDeletedConflict: View {
    @Environment(AppModel.self) private var model
    let root: String
    let change: GitChange
    let conflict: GitConflict
    let names: GitMergeNames
    @State private var colored: (source: String, text: AttributedString)?

    /// A cópia em disco pode ter edições; ela vale mais que a versão guardada pelo Git.
    private var kept: String? { conflict.working ?? conflict.current ?? conflict.incoming }

    var body: some View {
        let kept = kept
        VStack(alignment: .leading, spacing: 0) {
            InlineNotice(tone: .warning, title: title, detail: kept == nil ? UIText(.gitRemoveToFinish) : UIText(.gitChooseIfKept)) {
                HStack(spacing: Size.space2) {
                    Button(UIText(.gitRemoveFileMenu)) {
                        model.git.screen.confirmation = GitConfirmation(root: root, kind: .removeConflict(change, original: conflict.working))
                    }
                    .clickableCursor()
                    .buttonStyle(GitSmallButtonStyle(color: Palette.error))
                    if let kept {
                        Button(UIText(.gitKeepFile)) { Task { await model.git.finishConflict(change, original: conflict.working, result: kept, at: root) } }
                            .clickableCursor()
                            .buttonStyle(GitSmallButtonStyle(color: Palette.accent))
                    }
                }
                .disabled(model.git.busy.contains(root))
            }
            .padding(Size.space3)
            Divider().overlay(Palette.separator)
            if let kept {
                ScrollView([.horizontal, .vertical]) {
                    Text(colored?.source == kept ? colored?.text ?? AttributedString(kept) : AttributedString(kept)).font(.system(size: 12, design: .monospaced)).foregroundStyle(Palette.text)
                        .textSelection(.enabled).padding(Size.space3)
                }
                .defaultScrollAnchor(.topLeading)
                .accessibilityLabel(UIText(.gitFileContent))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: kept) {
            guard let kept else { return }
            let language = SyntaxHighlighter.language(forPath: change.path)
            let text = await Task.detached(priority: .userInitiated) { SyntaxHighlighter.shared.highlighted(kept, language: language) }.value
            if !Task.isCancelled { colored = text.map { (kept, $0) } }
        }
    }

    private var title: UIText {
        switch (conflict.current, conflict.incoming) {
        case (nil, nil): UIText(.gitDeletedBothSides)
        case (nil, _): UIText { [title = names.title(.current), title2 = names.title(.incoming)] text in .gitDeletedOneSide(title: text(title), title2: text(title2)) }
        default: UIText { [title = names.title(.incoming), title2 = names.title(.current)] text in .gitDeletedOneSide(title: text(title), title2: text(title2)) }
        }
    }
}
