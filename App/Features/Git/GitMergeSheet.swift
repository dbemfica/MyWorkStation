import SwiftUI
import Domain

/// Revisão do merge de uma branch em outra: o que vai, para onde e o que impede.
struct GitMergeSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let root: String
    @State private var source: String
    @State private var destination = ""
    @State private var branches: [String] = []
    @State private var review: GitMergeReview?
    @State private var failure: AppText?
    @State private var isMerging = false
    @State private var pushes = false
    @State private var cleans = false
    /// Cresce para ler tudo de novo com as mesmas branches.
    @State private var attempt = 0

    private struct Request: Equatable { let source: String, destination: String, attempt: Int }

    private static let shownCommits = 5

    init(root: String, source: String) {
        self.root = root
        _source = State(initialValue: source)
    }

    private var git: GitController { model.git }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                SectionTitle(text: UIText(.gitMerge))
                Spacer()
                IconButton(symbol: "xmark", label: UIText(.commonClose), size: Size.scmRowHeight, iconSize: 14) { dismiss() }.disabled(isMerging)
            }
            .padding(Size.space4)
            Divider().overlay(Palette.separator)
            VStack(alignment: .leading, spacing: Size.space3) {
                route
                if let failure { InlineNotice(tone: .error, title: UIText(failure)) }
                if let review { details(review) }
                else if failure == nil {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 80).accessibilityLabel(UIText(.gitComparingBranches))
                }
            }
            .padding(Size.space4)
            Divider().overlay(Palette.separator)
            footer
        }
        .frame(width: 540)
        .background(Palette.surface)
        .interactiveDismissDisabled(isMerging)
        .onChange(of: [source, destination]) { failure = nil }
        .task(id: Request(source: source, destination: destination, attempt: attempt)) { await load() }
    }

    // MARK: Origem e destino

    private var route: some View {
        HStack(spacing: Size.space2) {
            branchField(UIText(.gitFrom), selection: $source, detail: review.map { $0.plan.sourceFolder.map(folderName) ?? UIText(.gitNoOpenFolder) })
            Image(systemName: "arrow.right").foregroundStyle(Palette.accent).accessibilityHidden(true)
            branchField(UIText(.gitTo), selection: $destination, detail: review.map { folderName($0.plan.folder) })
        }
        .disabled(isMerging)
    }

    private func branchField(_ label: UIText, selection: Binding<String>, detail: UIText?) -> some View {
        Menu {
            ForEach(branches, id: \.self) { branch in
                Button { selection.wrappedValue = branch } label: {
                    if branch == selection.wrappedValue { Label(branch, systemImage: "checkmark") } else { Text(branch) }
                }
            }
        } label: {
            HStack(spacing: Size.space2) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(label).type(Typo.caption).foregroundStyle(Palette.textSecondary)
                    Label(selection.wrappedValue.isEmpty ? UIText(.gitChooseBranch) : .verbatim(selection.wrappedValue), systemImage: "arrow.triangle.branch")
                        .type(Typo.label).foregroundStyle(Palette.text).lineLimit(1).truncationMode(.middle)
                    Text(detail ?? .verbatim(" ")).type(Typo.caption).foregroundStyle(Palette.textSecondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.textSecondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, Size.space2)
            .gitField()
            .contentShape(Rectangle())
        }
        .clickableCursor()
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .frame(maxWidth: .infinity)
        .accessibilityLabel(label)
        .accessibilityValue(selection.wrappedValue)
    }

    private func folderName(_ path: String) -> UIText { UIText(.gitFolderInline(name: URL(fileURLWithPath: path).lastPathComponent)) }

    // MARK: Situação

    @ViewBuilder private func details(_ review: GitMergeReview) -> some View {
        if let block = review.block { blockNotice(block, review) } else { forecast(review) }
        if review.block != .sameBranch, review.block != .nothingToMerge {
            if review.pendingInSource > 0, review.canMerge || !review.plan.runsInSourceFolder {
                InlineNotice(tone: .warning, title: UIText(.gitUncommittedIn(count: review.pendingInSource, branch: review.plan.source)),
                             detail: UIText(.gitMergeOnlyCommits))
            }
            if review.plan.switchesBranch, review.canMerge {
                InlineNotice(tone: .neutral, title: UIText { [folderName = folderName(review.plan.folder), destination = review.plan.destination] text in .gitFolderSwitches(folderName: text(folderName), destination: destination) },
                             detail: UIText { [folderBranch = review.plan.folderBranch.map(UIText.verbatim) ?? UIText(.gitDetachedHead), destination = review.plan.destination] text in .gitFolderSwitchesHint(folderBranch: text(folderBranch), destination: destination) })
            }
            commits(review.preview)
        }
        if review.canMerge { options(review) }
    }

    private func forecast(_ review: GitMergeReview) -> some View {
        let preview = review.preview
        let sum = preview.sum
        let summary = UIText.joined([UIText(.gitCommits(count: preview.commitCount)), UIText(.activityFileCount(count: preview.fileCount)),
                                     .verbatim("+\(sum.added) −\(sum.removed)")])
        return switch preview.forecast {
        case .clean:
            InlineNotice(tone: .good, title: UIText(.gitNoConflictsWith(destination: review.plan.destination)), detail: summary)
        case .conflicts(let paths):
            InlineNotice(tone: .warning, title: UIText(.gitFilesInConflict(count: paths.count)),
                         detail: UIText { [names = conflictNames(paths)] text in .gitConflictDetail(names: text(names), summary: text(summary)) })
        case .unknown:
            InlineNotice(tone: .neutral, title: UIText(.gitConflictsUnknown), detail: UIText { text in .gitUnknownConflictDetail(summary: text(summary)) })
        }
    }

    @ViewBuilder private func blockNotice(_ block: GitMergeBlock, _ review: GitMergeReview) -> some View {
        let folder = folderName(review.plan.folder)
        switch block {
        case .sameBranch: InlineNotice(tone: .neutral, title: UIText(.gitChooseDifferentBranches))
        case .nothingToMerge: InlineNotice(tone: .good, title: UIText(.gitAlreadyMerged(source: review.plan.source, destination: review.plan.destination)), detail: UIText(.gitNoCommitsToTake))
        case .agentWorking:
            InlineNotice(tone: .error, title: UIText { [folder = folder] text in .gitAgentWorkingIn(folder: text(folder)) }, detail: UIText(.gitWaitTurnToMerge)) { retry }
        case .operation(let operation):
            InlineNotice(tone: .error, title: UIText { [rawValue = operation.rawValue, folder = folder] text in .gitOperationInFolder(rawValue: rawValue, folder: text(folder)) }, detail: UIText(.gitFinishOrAbort)) { openFolder(UIText(.gitOpen), review) }
        case .uncommitted(let changes):
            InlineNotice(tone: .error, title: UIText { text in .gitUncommittedInFolder(count: changes, folder: text(folder)) },
                         detail: UIText(.gitCommitOrStashFirst)) { openFolder(UIText(.gitGoToCommit), review) }
        }
    }

    private var retry: some View {
        Button(UIText(.gitCheckAgain)) { attempt += 1 }.clickableCursor().buttonStyle(GitSmallButtonStyle())
    }

    private func openFolder(_ title: UIText, _ review: GitMergeReview) -> some View {
        Button(title) {
            dismiss()
            Task { await git.open(review.plan.folder) }
        }
        .clickableCursor()
        .buttonStyle(GitSmallButtonStyle())
    }

    private func commits(_ preview: GitMergePreview) -> some View {
        let shown = preview.commits.prefix(Self.shownCommits)
        return VStack(spacing: 0) {
            ForEach(shown) { revision in
                HStack(spacing: Size.space2) {
                    Text(revision.commit.subject).foregroundStyle(Palette.text).lineLimit(1)
                    Spacer(minLength: Size.space2)
                    Text(GitDates.relative(revision.date)).foregroundStyle(Palette.textSecondary).fixedSize()
                }
                .padding(.horizontal, 10)
                .frame(height: Size.scmRowHeight)
                .accessibilityElement(children: .combine)
                if revision.id != shown.last?.id { Divider().overlay(Palette.separator) }
            }
            if preview.commitCount > shown.count {
                Divider().overlay(Palette.separator)
                Text(UIText(.gitAndMore(shownCount: "\(preview.commitCount - shown.count)"))).foregroundStyle(Palette.textSecondary)
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity, minHeight: Size.scmRowHeight, alignment: .leading)
            }
        }
        .type(Typo.metadata)
        .gitField(border: Palette.separator)
    }

    // MARK: Depois do merge

    private func options(_ review: GitMergeReview) -> some View {
        let hasConflicts = if case .conflicts = review.preview.forecast { true } else { false }
        return VStack(alignment: .leading, spacing: Size.space2) {
            Text(UIText(.gitAfterMerge)).type(Typo.metadata).foregroundStyle(Palette.textSecondary).accessibilityAddTraits(.isHeader)
            if hasConflicts {
                Text(UIText(.gitAfterConflicts(destination: review.plan.destination)))
                    .type(Typo.metadata).foregroundStyle(Palette.textSecondary)
            } else {
                Toggle(UIText(.gitPushToRemote(destination: review.plan.destination)), isOn: $pushes).clickableCursor()
                switch review.cleanup {
                case .worktreeAndBranch: Toggle(UIText(.gitRemoveWorktreeAndBranch), isOn: $cleans).clickableCursor()
                case .branch: Toggle(UIText(.gitDeleteBranchNamed(source: review.plan.source)), isOn: $cleans).clickableCursor()
                case .blockedByChanges: kept(UIText(.gitKeptByChanges))
                case .blockedBySession: kept(UIText(.gitKeptBySession))
                case nil: EmptyView()
                }
            }
        }
        .toggleStyle(.checkbox)
        .type(Typo.body)
        .foregroundStyle(Palette.text)
        .tint(Palette.accent)
        .disabled(isMerging)
    }

    private func kept(_ reason: UIText) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Toggle(UIText(.gitRemoveWorktreeAndBranch), isOn: .constant(false)).clickableCursor().disabled(true)
            Text(reason).type(Typo.metadata).foregroundStyle(Palette.textSecondary).padding(.leading, 20)
        }
    }

    private var footer: some View {
        HStack(spacing: Size.space2) {
            if isMerging { ProgressView().controlSize(.small).accessibilityLabel(UIText(.gitMerging)) }
            Spacer()
            Button(UIText(.commonCancel), role: .cancel) { dismiss() }
                .clickableCursor()
                .buttonStyle(WSButtonStyle())
                .keyboardShortcut(.cancelAction)
                .disabled(isMerging)
            if review?.block != .nothingToMerge {
                Button(actionLabel) { merge() }
                    .clickableCursor()
                    .buttonStyle(WSButtonStyle(variant: .primary))
                    .disabled(isMerging || review?.canMerge != true)
            }
        }
        .padding(.horizontal, Size.space4)
        .padding(.vertical, Size.space3)
    }

    private var actionLabel: UIText {
        if case .conflicts? = review?.preview.forecast { return UIText(.gitMergeAndResolve) }
        return destination.isEmpty ? UIText(.gitMerge) : UIText(.gitMergeIntoNamed(destination: destination))
    }

    private func conflictNames(_ paths: [String]) -> UIText {
        let names = paths.prefix(3).map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: " · ")
        return paths.count > 3 ? UIText(.gitNamesAndMore(names: names, number: "\(paths.count - 3)")) : .verbatim(names)
    }

    // MARK: Ações

    private func load() async {
        review = nil
        do {
            if branches.isEmpty {
                branches = try await git.references(at: root).filter { $0.kind == .branch }.map(\.name)
            }
            if destination.isEmpty {
                // Mudar o destino refaz a leitura.
                if let standard = git.details[root]?.mergeDestination { destination = standard }
                else { failure = AppText("git.chooseDestination", "Escolha a branch de destino.") }
                return
            }
            let loaded = try await git.reviewMerge(source, into: destination, at: root)
            guard !Task.isCancelled else { return }
            cleans = false
            review = loaded
        } catch {
            if !Task.isCancelled { failure = WorkspaceErrorText.describe(error) }
        }
    }

    private func merge() {
        guard let review else { return }
        isMerging = true
        failure = nil
        let hasConflicts = if case .conflicts = review.preview.forecast { true } else { false }
        Task {
            let outcome = await git.merge(review, pushing: pushes && !hasConflicts, cleaning: cleans && !hasConflicts)
            isMerging = false
            switch outcome {
            case .merged, .conflicts: dismiss()
            case .stale:
                failure = AppText("git.mergeStale", "A situação mudou e nada foi feito. Revise e tente de novo.")
                attempt += 1
            case .failed:
                failure = git.error ?? AppText("git.mergeFailed", "O Git não conseguiu concluir o merge.")
                attempt += 1
            }
        }
    }
}
