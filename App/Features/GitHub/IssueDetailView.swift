import SwiftUI
import Domain
import Application

struct IssueDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    let number: Int

    var body: some View {
        let area = model.gitHub
        GitHubBackButton()
        // Até o detalhe chegar, mostra o que a lista já tem.
        if let issue = area.issueDetail ?? area.issues.first(where: { $0.number == number }) {
            let hasSession = model.issuesInSession.contains(number)
            let pulls = area.pullRequests(closing: number)
            ViewHeader(title: .verbatim("#\(number) · \(issue.title)"),
                       subtitle: .joined([issue.author.map { UIText(.githubCreatedBy(value: $0)) }, issue.createdAt.map(UIText.dateTime)])) {
                if issue.isOpen { ImplementButton(issue: issue, hasSession: hasSession) }
                Button(UIText(.githubEdit), systemImage: "pencil") { area.beginEdit() }
                    .buttonStyle(WSButtonStyle())
                    .disabled(area.issueDetail == nil || area.edit != nil || model.isGitHubOffline)
                menu(issue)
            }
            GitHubNotices(error: area.detailError) { await area.loadDetail() }
            HStack(spacing: Size.space2) {
                Pill(text: issue.isOpen ? UIText(.githubIssueOpen) : UIText(.githubIssueClosed), tone: issue.isOpen ? .good : .neutral)
                IssueTags(labels: issue.labels.map(\.name), hasSession: hasSession)
            }
            .padding(.bottom, Size.space4)
            if area.edit != nil {
                editor
            } else {
                GitHubPanel(title: UIText(.githubFieldDescription)) {
                    if let text = area.issueDetail?.body { RemoteMarkdown(text: text, empty: UIText(.dashboardNoDescription)) }
                    else if area.isLoadingDetail { GitHubLoading() }
                }
            }
            GitHubPanel(title: UIText(.githubLinkedPullRequests)) {
                if pulls.isEmpty {
                    Text(UIText(.githubNoLinkedPullRequests)).type(Typo.body).foregroundStyle(Palette.textSecondary)
                } else {
                    GroupedList {
                        ForEach(pulls) { item in
                            let pr = item.pullRequest
                            ListRow(symbol: "arrow.triangle.pull", title: .verbatim("#\(pr.number) · \(pr.title)"),
                                    detail: .joined([pr.stateLabel, pr.sourceBranch.map(UIText.verbatim)])) {
                                area.open(.pullRequest(pr.number))
                            }
                        }
                    }
                }
            }
        } else {
            GitHubNotices(error: area.detailError) { await area.loadDetail() }
            if area.isLoadingDetail { GitHubLoading() }
        }
    }

    private func menu(_ issue: RepositoryIssue) -> some View {
        Menu {
            Button(issue.isOpen ? UIText(.githubCloseIssue) : UIText(.githubReopenIssue)) { model.requestIssueState(issue) }.disabled(model.isGitHubOffline)
            if let url = issue.url { Button(UIText(.panelOpenInBrowser)) { openURL(url) } }
            Divider()
            Button(UIText(.githubDeleteIssueMenu), role: .destructive) { model.requestIssueDeletion(issue) }.disabled(model.isGitHubOffline)
        } label: { Image(systemName: "ellipsis") }
            .clickableCursor()
            .menuStyle(.borderlessButton).fixedSize()
            .accessibilityLabel(UIText(.githubIssueActions(number: "\(issue.number)")))
    }

    private var editor: some View {
        let area = model.gitHub
        return GitHubPanel(title: UIText(.githubEditIssue)) {
            if area.hasConflict {
                InlineNotice(tone: .warning, title: UIText(.githubIssueChanged), detail: UIText(.githubIssueChangedHint)) {
                    Button(UIText(.githubKeepMyText)) { Task { await area.keepEditOverCurrentVersion() } }.buttonStyle(WSButtonStyle(variant: .link))
                    Button(UIText(.githubUseGitHubText)) { area.cancelEdit() }.buttonStyle(WSButtonStyle(variant: .link))
                }
            }
            LabeledField(label: UIText(.githubFieldTitle), placeholder: UIText(.githubIssueSummary),
                         text: Binding(get: { area.edit?.title ?? "" }, set: { area.edit?.title = $0 }))
            LabeledEditor(label: UIText(.githubFieldDescription), text: Binding(get: { area.edit?.body ?? "" }, set: { area.edit?.body = $0 }), height: 220)
            LabelPicker(available: area.labels, selection: Binding(get: { area.edit?.labels ?? [] }, set: { area.edit?.labels = $0 }))
            HStack {
                Spacer()
                Button(UIText(.githubCancelEditing)) { area.cancelEdit() }.buttonStyle(WSButtonStyle())
                Button(UIText(.githubReviewAndSave), systemImage: "checkmark") { model.requestIssueUpdate() }
                    .buttonStyle(WSButtonStyle(variant: .primary))
                    .disabled(area.edit?.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false || area.hasConflict || model.isGitHubOffline)
            }
        }
    }
}
