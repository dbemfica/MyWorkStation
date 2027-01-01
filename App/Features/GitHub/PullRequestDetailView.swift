import SwiftUI
import Domain
import Application

struct PullRequestDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    let number: Int
    @State private var comment = ""

    var body: some View {
        let area = model.gitHub
        GitHubBackButton()
        if let item = area.pullRequestDetail?.item ?? area.pullRequests.first(where: { $0.pullRequest.number == number }) {
            let pr = item.pullRequest
            ViewHeader(title: UIText(.githubPullRequestTitle(number: "\(number)", title: pr.title)),
                       subtitle: .joined([pr.author.map(UIText.verbatim), area.pullRequestDetail?.createdAt.map(UIText.dateTime),
                                  pr.sourceBranch.map { .verbatim("\($0) → \(pr.targetBranch ?? "")") }])) {
                if let url = pr.url { Button(UIText(.panelOpenInBrowser), systemImage: "safari") { openURL(url) }.buttonStyle(WSButtonStyle(variant: .quiet)).fixedSize() }
                if item.isOpen {
                    Menu(UIText(.githubMerge)) {
                        ForEach(MergeMethod.allCases, id: \.self) { method in
                            Button(.verbatim(method.label)) { model.requestMerge(pr, method, on: AppModel.gitHubID) }
                        }
                    }
                    .clickableCursor()
                    .fixedSize()
                    .disabled(model.isGitHubOffline || pr.state == .draft)
                }
            }
            GitHubNotices(error: area.detailError) { await area.loadDetail() }
            HStack(spacing: Size.space2) {
                pr.statePill
                pr.checksPill
                ForEach(item.closes, id: \.self) { issue in
                    Button(UIText(.githubIssueNumber(issue: "\(issue)")), systemImage: "smallcircle.filled.circle") { area.open(.issue(issue)) }
                        .buttonStyle(WSButtonStyle(variant: .link))
                }
            }
            .padding(.bottom, Size.space4)
            GitHubPanel(title: UIText(.githubFieldDescription)) {
                if let detail = area.pullRequestDetail { RemoteMarkdown(text: detail.body, empty: UIText(.dashboardNoDescription)) }
                else if area.isLoadingDetail { GitHubLoading() }
            }
            if item.isOpen { review(pr) }
            files(pr)
        } else {
            GitHubNotices(error: area.detailError) { await area.loadDetail() }
            if area.isLoadingDetail { GitHubLoading() }
        }
    }

    private func review(_ pr: PullRequest) -> some View {
        let isEmpty = comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return GitHubPanel(title: UIText(.githubReview)) {
            LabeledEditor(label: UIText(.githubReviewComment), text: $comment, height: 70)
            HStack {
                Spacer()
                Button(UIText(.githubComment)) { send(pr, .comment) }.buttonStyle(WSButtonStyle()).disabled(isEmpty)
                Button(UIText(.githubRequestChanges)) { send(pr, .requestChanges) }.buttonStyle(WSButtonStyle()).disabled(isEmpty)
                Button(UIText(.githubApprove), systemImage: "checkmark") { send(pr, .approve) }.buttonStyle(WSButtonStyle(variant: .primary))
            }
            .disabled(model.isGitHubOffline)
        }
    }

    private func send(_ pr: PullRequest, _ action: ReviewAction) {
        model.requestReview(pr, action, comment: comment, on: AppModel.gitHubID) { comment = "" }
    }

    private func files(_ pr: PullRequest) -> some View {
        let area = model.gitHub
        let totals = area.pullRequestDetail.map { UIText(.githubFileTotals(count: $0.changedFiles, additions: "\($0.additions)", deletions: "\($0.deletions)")) }
        return GitHubPanel(title: UIText(.githubChangedFiles)) {
            if let totals { Text(totals).type(Typo.metadata).foregroundStyle(Palette.textSecondary) }
            if let error = area.diffError {
                InlineNotice(tone: .warning, title: UIText(.githubDiffUnavailable), detail: UIText(error)) {
                    if let url = pr.url { Button(UIText(.githubViewOnGitHub)) { openURL(url) }.buttonStyle(WSButtonStyle(variant: .link)) }
                }
            }
            if let files = area.files {
                if files.isEmpty { Text(UIText(.githubNoTextChanges)).type(Typo.body).foregroundStyle(Palette.textSecondary) }
                LazyVStack(alignment: .leading, spacing: Size.space2) {
                    ForEach(files) { file in PullRequestFileView(file: file, startsOpen: file.id == files.first?.id) }
                }
            } else if area.isLoadingDetail {
                GitHubLoading()
            }
        }
    }
}

/// Um arquivo do diff. O conteúdo só é montado quando aberto.
private struct PullRequestFileView: View {
    let file: PatchFile
    @State private var isOpen: Bool

    init(file: PatchFile, startsOpen: Bool) {
        self.file = file
        _isOpen = State(initialValue: startsOpen)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space2) {
            Button { isOpen.toggle() } label: {
                HStack(spacing: Size.space2) {
                    Image(systemName: isOpen ? "chevron.down" : "chevron.right").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Palette.textSecondary).frame(width: 14)
                    Text(file.path).font(.system(size: 13, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: Size.space2)
                    Text("+\(file.additions)").foregroundStyle(Palette.success)
                    Text("−\(file.deletions)").foregroundStyle(Palette.error)
                }
                .type(Typo.metadata)
                .contentShape(Rectangle())
            }
            .clickableCursor()
            .buttonStyle(.plain)
            .focusRing()
            .accessibilityLabel(UIText(.githubFileNamed(path: file.path)))
            .accessibilityValue(UIText(isOpen ? .githubFileOpen(additions: "\(file.additions)", deletions: "\(file.deletions)")
                                : .githubFileClosed(additions: "\(file.additions)", deletions: "\(file.deletions)")))
            if isOpen {
                // O diff rola dentro da própria altura, limitada para a página continuar navegável.
                GitDiffView(patch: file.patch, path: file.path)
                    .frame(height: min(480, 90 + CGFloat(file.additions + file.deletions + 6) * 20))
            }
        }
        .padding(Size.space3)
        .background(RoundedRectangle(cornerRadius: 9).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(Palette.border, lineWidth: Size.borderWidth))
    }
}
