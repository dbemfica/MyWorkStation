import SwiftUI
import Domain

/// Commits que mudaram um arquivo. Escolher um abre o diff dele numa aba.
struct GitFileHistoryView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let root: String
    let path: String
    @State private var revisions: [GitRevision] = []
    @State private var failure: AppText?
    @State private var isLoading = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    SectionTitle(text: UIText(.gitFileHistory))
                    Text(path).font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.textSecondary)
                        .lineLimit(1).truncationMode(.middle).help(path)
                }
                Spacer()
                IconButton(symbol: "xmark", label: UIText(.commonClose), size: Size.scmRowHeight, iconSize: 14) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(Size.space4)
            Divider().overlay(Palette.separator)
            if let failure { InlineNotice(tone: .error, title: UIText(failure)).padding(Size.space3) }
            ScrollView {
                LazyVStack(spacing: 2) {
                    if isLoading { ProgressView().controlSize(.small).padding(Size.space4) }
                    else if revisions.isEmpty, failure == nil { EmptyState(message: UIText(.gitNoFileCommits)).padding(Size.space3) }
                    ForEach(revisions, content: row)
                }
                .padding(Size.space2)
            }
        }
        .frame(width: 560, height: 420)
        .background(Palette.surface)
        .task {
            do { revisions = try await model.git.revisions(of: path, at: root) }
            catch { if !Task.isCancelled { failure = WorkspaceErrorText.describe(error) } }
            isLoading = false
        }
    }

    private func row(_ revision: GitRevision) -> some View {
        Button { open(revision) } label: {
            HStack(spacing: Size.space3) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(revision.commit.subject).type(Typo.body).foregroundStyle(Palette.text).lineLimit(1)
                    Text(detail(revision)).type(Typo.caption).foregroundStyle(Palette.textSecondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Text(revision.id.prefix(7)).font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.accent)
            }
            .padding(.horizontal, Size.space3)
            .frame(height: 46)
            .contentShape(Rectangle())
        }
        .clickableCursor()
        .buttonStyle(PressFeedbackStyle())
        .focusRing()
        .accessibilityLabel(revision.commit.subject)
        .accessibilityHint(UIText(.gitOpensCommitTab))
    }

    private func detail(_ revision: GitRevision) -> UIText {
        .joined([.verbatim(revision.author), GitDates.relative(revision.date),
                 revision.file?.previousPath.map { UIText(.gitRenamedFrom(path: $0)) }])
    }

    private func open(_ revision: GitRevision) {
        // Merges não informam o arquivo; o diff deles fica limitado ao que está em consulta.
        let item = GitRevision(commit: revision.commit, author: revision.author, date: revision.date,
                               file: revision.file ?? GitHistoryFile(path: path, status: "M"))
        dismiss()
        Task { await model.git.show(.revision(item), at: root) }
    }
}
