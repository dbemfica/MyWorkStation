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
            ViewHeader(title: "PR #\(number) · \(pr.title)",
                       subtitle: [pr.author, area.pullRequestDetail?.createdAt?.formatted(date: .abbreviated, time: .shortened),
                                  pr.sourceBranch.map { "\($0) → \(pr.targetBranch ?? "")" }].compactMap { $0 }.joined(separator: " · ")) {
                if let url = pr.url { Button("Abrir no navegador", systemImage: "safari") { openURL(url) }.buttonStyle(WSButtonStyle(variant: .quiet)).fixedSize() }
                if item.isOpen {
                    Menu("Mesclar") {
                        ForEach(MergeMethod.allCases, id: \.self) { method in
                            Button(method.label) { model.requestMerge(pr, method, on: AppModel.gitHubID) }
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
                    Button("Issue #\(issue)", systemImage: "smallcircle.filled.circle") { area.open(.issue(issue)) }
                        .buttonStyle(WSButtonStyle(variant: .link))
                }
            }
            .padding(.bottom, Size.space4)
            GitHubPanel(title: "Descrição") {
                if let detail = area.pullRequestDetail { RemoteMarkdown(text: detail.body, empty: "Sem descrição.") }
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
        return GitHubPanel(title: "Revisão") {
            LabeledEditor(label: "Comentário da revisão", text: $comment, height: 70)
            HStack {
                Spacer()
                Button("Comentar") { send(pr, .comment) }.buttonStyle(WSButtonStyle()).disabled(isEmpty)
                Button("Solicitar alterações") { send(pr, .requestChanges) }.buttonStyle(WSButtonStyle()).disabled(isEmpty)
                Button("Aprovar", systemImage: "checkmark") { send(pr, .approve) }.buttonStyle(WSButtonStyle(variant: .primary))
            }
            .disabled(model.isGitHubOffline)
        }
    }

    private func send(_ pr: PullRequest, _ action: ReviewAction) {
        model.requestReview(pr, action, comment: comment, on: AppModel.gitHubID) { comment = "" }
    }

    private func files(_ pr: PullRequest) -> some View {
        let area = model.gitHub
        let totals = area.pullRequestDetail.map { "\($0.changedFiles) \($0.changedFiles == 1 ? "arquivo" : "arquivos") · +\($0.additions) −\($0.deletions)" }
        return GitHubPanel(title: "Arquivos alterados") {
            if let totals { Text(totals).type(Typo.metadata).foregroundStyle(Palette.textSecondary) }
            if let error = area.diffError {
                InlineNotice(tone: .warning, title: "O diff não está disponível", detail: error) {
                    if let url = pr.url { Button("Ver no GitHub") { openURL(url) }.buttonStyle(WSButtonStyle(variant: .link)) }
                }
            }
            if let files = area.files {
                if files.isEmpty { Text("Nenhuma mudança textual.").type(Typo.body).foregroundStyle(Palette.textSecondary) }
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
            .accessibilityLabel("Arquivo \(file.path)")
            .accessibilityValue("\(isOpen ? "aberto" : "fechado"), linhas adicionadas: \(file.additions), removidas: \(file.deletions)")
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
