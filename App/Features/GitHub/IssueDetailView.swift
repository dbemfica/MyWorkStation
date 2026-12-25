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
            ViewHeader(title: "#\(number) · \(issue.title)",
                       subtitle: [issue.author.map { "Criada por \($0)" }, issue.createdAt?.formatted(date: .abbreviated, time: .shortened)]
                           .compactMap { $0 }.joined(separator: " · ")) {
                if issue.isOpen { ImplementButton(issue: issue, hasSession: hasSession) }
                Button("Editar", systemImage: "pencil") { area.beginEdit() }
                    .buttonStyle(WSButtonStyle())
                    .disabled(area.issueDetail == nil || area.edit != nil || model.isGitHubOffline)
                menu(issue)
            }
            GitHubNotices(error: area.detailError) { await area.loadDetail() }
            HStack(spacing: Size.space2) {
                Pill(text: issue.isOpen ? "Aberta" : "Fechada", tone: issue.isOpen ? .good : .neutral)
                IssueTags(labels: issue.labels.map(\.name), hasSession: hasSession)
            }
            .padding(.bottom, Size.space4)
            if area.edit != nil {
                editor
            } else {
                GitHubPanel(title: "Descrição") {
                    if let text = area.issueDetail?.body { RemoteMarkdown(text: text, empty: "Sem descrição.") }
                    else if area.isLoadingDetail { GitHubLoading() }
                }
            }
            GitHubPanel(title: "Pull requests ligados") {
                if pulls.isEmpty {
                    Text("Nenhum pull request recente fecha esta issue.").type(Typo.body).foregroundStyle(Palette.textSecondary)
                } else {
                    GroupedList {
                        ForEach(pulls) { item in
                            let pr = item.pullRequest
                            ListRow(symbol: "arrow.triangle.pull", title: "#\(pr.number) · \(pr.title)",
                                    detail: [pr.stateLabel, pr.sourceBranch].compactMap { $0 }.joined(separator: " · ")) {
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
            Button(issue.isOpen ? "Fechar issue" : "Reabrir issue") { model.requestIssueState(issue) }.disabled(model.isGitHubOffline)
            if let url = issue.url { Button("Abrir no navegador") { openURL(url) } }
            Divider()
            Button("Excluir issue…", role: .destructive) { model.requestIssueDeletion(issue) }.disabled(model.isGitHubOffline)
        } label: { Image(systemName: "ellipsis") }
            .clickableCursor()
            .menuStyle(.borderlessButton).fixedSize()
            .accessibilityLabel("Ações da issue #\(issue.number)")
    }

    private var editor: some View {
        let area = model.gitHub
        return GitHubPanel(title: "Editar issue") {
            if area.hasConflict {
                InlineNotice(tone: .warning, title: "A issue mudou no GitHub", detail: "Seu texto foi mantido e ainda não foi salvo.") {
                    Button("Manter meu texto") { Task { await area.keepEditOverCurrentVersion() } }.buttonStyle(WSButtonStyle(variant: .link))
                    Button("Usar a do GitHub") { area.cancelEdit() }.buttonStyle(WSButtonStyle(variant: .link))
                }
            }
            LabeledField(label: "Título", placeholder: "Resumo da issue",
                         text: Binding(get: { area.edit?.title ?? "" }, set: { area.edit?.title = $0 }))
            LabeledEditor(label: "Descrição", text: Binding(get: { area.edit?.body ?? "" }, set: { area.edit?.body = $0 }), height: 220)
            LabelPicker(available: area.labels, selection: Binding(get: { area.edit?.labels ?? [] }, set: { area.edit?.labels = $0 }))
            HStack {
                Spacer()
                Button("Cancelar edição") { area.cancelEdit() }.buttonStyle(WSButtonStyle())
                Button("Revisar e salvar", systemImage: "checkmark") { model.requestIssueUpdate() }
                    .buttonStyle(WSButtonStyle(variant: .primary))
                    .disabled(area.edit?.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false || area.hasConflict || model.isGitHubOffline)
            }
        }
    }
}
