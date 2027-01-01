import SwiftUI
import Domain

/// Aba de um commit: mensagem, autoria, etiquetas e arquivos alterados.
struct GitCommitPage: View {
    @Environment(AppModel.self) private var model
    let root: String
    let revision: GitRevision
    @State private var loaded: (id: String, details: GitCommitDetails)?
    @State private var failure: AppText?
    @State private var width: CGFloat = 1000

    private var details: GitCommitDetails? { loaded?.id == revision.id ? loaded?.details : nil }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                card
                    .padding(.bottom, Size.space3)
                if let failure { InlineNotice(tone: .error, title: UIText(failure)) }
                else if let details { files(details) }
                else { ProgressView(UIText(.gitLoadingCommit)).controlSize(.small).frame(maxWidth: .infinity).padding(Size.space5) }
            }
            .padding(Size.space4)
        }
        .defaultScrollAnchor(.top)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task(id: revision.id) {
            failure = nil
            do {
                let details = try await model.git.commitDetails(revision.commit, at: root)
                if !Task.isCancelled { loaded = (revision.id, details) }
            } catch { if !Task.isCancelled { failure = WorkspaceErrorText.describe(error) } }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(UIText(.gitCommitNamed(shortID: revision.commit.shortID)))
    }

    // MARK: - Mensagem

    private var card: some View {
        let commit = revision.commit
        return VStack(alignment: .leading, spacing: Size.space3) {
            let layout = width >= 620 ? AnyLayout(HStackLayout(alignment: .top, spacing: Size.space3))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: Size.space3))
            layout {
                if !commit.labels.isEmpty { labels(commit.labels) }
                if width >= 620 { Spacer(minLength: 0) }
                actions(commit)
            }
            Text(commit.subject).type(Typo.sectionTitle).foregroundStyle(Palette.text).accessibilityAddTraits(.isHeader)
            if let details {
                Text(details.body.isEmpty ? UIText(.dashboardNoDescription) : .verbatim(details.body)).type(Typo.body)
                    .foregroundStyle(details.body.isEmpty ? Palette.textTertiary : Palette.textSecondary)
            }
            Divider().overlay(Palette.separator)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Size.space4) { metadata }
                VStack(alignment: .leading, spacing: Size.space2) { metadata }
            }
            .type(Typo.metadata)
            .foregroundStyle(Palette.textSecondary)
        }
        .textSelection(.enabled)
        .padding(Size.space4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(radius: Size.radiusCard)
    }

    private func labels(_ labels: [GitCommitLabel]) -> some View {
        // Um commit pode acumular dezenas de tags e branches; as primeiras bastam e a dica traz todas.
        let shown = labels.prefix(width >= 620 ? 4 : 2)
        return HStack(spacing: Size.space1) {
            ForEach(shown, id: \.self) { GitLabelPill(label: $0) }
            if labels.count > shown.count {
                Text("+\(labels.count - shown.count)").type(Typo.caption).foregroundStyle(Palette.textSecondary)
                    .help(labels.map(\.name).joined(separator: "\n"))
            }
        }
        .frame(minHeight: 26)
    }

    private func actions(_ commit: GitCommit) -> some View {
        HStack(spacing: Size.space2) {
            Button(commit.shortID, systemImage: "doc.on.doc") { model.copyCommitHash(commit) }
                .clickableCursor()
                .font(.system(size: 12, design: .monospaced))
                .buttonStyle(GitSmallButtonStyle())
                .help(UIText(.gitCopyFullHash))
                .accessibilityLabel(UIText(.gitCopyHashNamed(shortID: commit.shortID)))
            Button(.verbatim("Cherry-pick…")) { model.git.screen.confirmation = GitConfirmation(root: root, kind: .cherryPick(commit)) }
                .clickableCursor()
                .buttonStyle(GitSmallButtonStyle())
                .disabled(isBlocked)
            Button(UIText(.gitRevertMenu)) { model.git.screen.confirmation = GitConfirmation(root: root, kind: .revert(commit)) }
                .clickableCursor()
                .buttonStyle(GitSmallButtonStyle())
                .disabled(isBlocked)
        }
    }

    private var isBlocked: Bool { model.git.busy.contains(root) || model.git.activeOperation != nil }

    @ViewBuilder private var metadata: some View {
        let parents = revision.commit.parents
        HStack(spacing: Size.space2) {
            Text(initials).font(.system(size: 9, weight: .semibold)).foregroundStyle(Palette.accent)
                .frame(width: 22, height: 22).background(Circle().fill(Palette.selection)).accessibilityHidden(true)
            Text(revision.author).foregroundStyle(Palette.text)
        }
        .fixedSize()
        Text(GitDates.relative(revision.date)).fixedSize()
            .help(UIText.date(revision.date, .dateTime.day().month().year().hour().minute()))
        HStack(spacing: Size.space1) {
            Text(parents.isEmpty ? UIText(.gitInitialCommit) : parents.count == 1 ? UIText(.gitParent) : UIText(.gitParents))
            Text(parents.map { String($0.prefix(7)) }.joined(separator: ", ")).font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.info)
        }
        .fixedSize()
    }

    private var initials: String {
        let words = revision.author.split(separator: " ")
        return ([words.first, words.count > 1 ? words.last : nil].compactMap { $0?.first }).map(String.init).joined().uppercased()
    }

    // MARK: - Arquivos

    @ViewBuilder private func files(_ details: GitCommitDetails) -> some View {
        HStack(spacing: Size.space2) {
            Text(UIText(.gitChangedFilesCount(filesCount: "\(details.files.count)"))).type(Typo.label).foregroundStyle(Palette.text).accessibilityAddTraits(.isHeader)
            if revision.commit.isMerge {
                Text(UIText(.gitRelativeToFirstParent)).type(Typo.caption).foregroundStyle(Palette.textSecondary)
            }
            Spacer(minLength: 0)
            GitTotalsText(totals: details.sum)
        }
        .padding(.horizontal, Size.space3)
        .frame(height: 36)
        .background(Palette.sidebar)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.separator).frame(height: 1) }
        if details.files.isEmpty { EmptyState(message: UIText(.gitCommitChangesNothing)).padding(Size.space3) }
        ForEach(details.files) { file in
            GitCommitFileRow(file: file, totals: details.totals[file.path]) {
                Task { await model.git.show(.revision(revision.showing(file)), at: root) }
            }
        }
    }
}

private struct GitCommitFileRow: View {
    let file: GitHistoryFile
    let totals: GitLineTotals?
    let open: () -> Void
    @State private var isHovering = false

    var body: some View {
        // O estado traz a semelhança em renomeados, como "R091"; só a letra interessa.
        let change = GitChange(path: file.path, originalPath: file.previousPath, group: .staged, code: file.status.first ?? "M")
        Button(action: open) {
            HStack(spacing: Size.space2) {
                Text(change.letter).font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(change.stateColor).frame(width: 14)
                GitLanguageBadge(name: change.name)
                Text(change.name).foregroundStyle(Palette.text).strikethrough(change.code == "D").layoutPriority(1)
                Text(change.folder).foregroundStyle(Palette.textTertiary).truncationMode(.head)
                Spacer(minLength: Size.space2)
                if let totals { GitTotalsText(totals: totals) }
            }
            .type(Typo.metadata)
            .lineLimit(1)
            .padding(.horizontal, Size.space3)
            .frame(height: 32)
            .background(isHovering ? Palette.hover : .clear)
            .contentShape(Rectangle())
        }
        .clickableCursor()
        .buttonStyle(.plain)
        .focusRing(radius: 0)
        .onHover { isHovering = $0 }
        .help(file.previousPath.map { "\($0) → \(file.path)" } ?? file.path)
        .accessibilityLabel(UIText(.gitOpenInCommit(path: file.path)))
        .accessibilityValue(change.stateName)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.separator.opacity(0.5)).frame(height: 1) }
    }
}

struct GitTotalsText: View {
    let totals: GitLineTotals

    var body: some View {
        HStack(spacing: Size.space1) {
            Text("+\(totals.added)").foregroundStyle(Palette.success)
            Text("−\(totals.removed)").foregroundStyle(Palette.error)
        }
        .font(.system(size: 11, design: .monospaced))
        .fixedSize()
        .accessibilityElement()
        .accessibilityLabel(UIText(.gitLineTotals(added: "\(totals.added)", removed: "\(totals.removed)")))
    }
}

/// Ações de um commit no menu de contexto.
struct GitCommitActions: View {
    @Environment(AppModel.self) private var model
    let root: String
    let commit: GitCommit

    var body: some View {
        let git = model.git
        let isBlocked = git.busy.contains(root) || git.activeOperation != nil
        Button(UIText(.gitCopyHash)) { model.copyCommitHash(commit) }.clickableCursor()
        Divider()
        Button(.verbatim("Cherry-pick…")) { git.screen.confirmation = GitConfirmation(root: root, kind: .cherryPick(commit)) }.clickableCursor().disabled(isBlocked)
        Button(UIText(.gitRevertMenu)) { git.screen.confirmation = GitConfirmation(root: root, kind: .revert(commit)) }.clickableCursor().disabled(isBlocked)
    }
}

extension AppModel {
    func copyCommitHash(_ commit: GitCommit) { showToast(conversationActions.copyText(commit.id)) }
}
