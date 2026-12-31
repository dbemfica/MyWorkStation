import SwiftUI
import Domain
import Application

/// Área do GitHub: um repositório por vez, com quadro de issues, detalhes e Actions.
struct GitHubView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let area = model.gitHub
        VStack(alignment: .leading, spacing: 0) {
            switch area.page {
            case .issues: IssueBoardView()
            case .actions: actions(area.repository)
            case .issue(let number): IssueDetailView(number: number).id(number)
            case .pullRequest(let number): PullRequestDetailView(number: number).id(number)
            }
        }
        .task(id: ListKey(repository: area.repository, token: model.workRefreshToken)) { await area.load() }
        .task(id: DetailKey(page: area.page, repository: area.repository, token: model.workRefreshToken)) { await area.loadDetail() }
    }

    private struct ListKey: Hashable { let repository: String?; let token: Int }
    private struct DetailKey: Hashable { let page: RepositoryWorkController.Page; let repository: String?; let token: Int }

    @ViewBuilder private func actions(_ repository: String?) -> some View {
        if let repository {
            WorkAreaView(connector: AppModel.gitHubID, title: UIText(.githubActions), sections: [.actions], repository: repository).id(repository)
        } else {
            GitHubRepositoryNotice()
        }
    }
}

/// Offline e falhas de leitura, com o último resultado mantido abaixo.
struct GitHubNotices: View {
    @Environment(AppModel.self) private var model
    let error: AppText?
    let retry: () async -> Void

    var body: some View {
        if model.isGitHubOffline {
            InlineNotice(tone: .warning, title: UIText(.commonOffline), detail: UIText(.githubOfflineHint)) {}
                .padding(.bottom, Size.space3)
        }
        if let error {
            InlineNotice(tone: .warning, title: UIText(.teamsUpdateFailed), detail: UIText(error)) {
                Button(UIText(.conversationTryAgain)) { Task { await retry() } }.buttonStyle(WSButtonStyle(variant: .link))
            }
            .padding(.bottom, Size.space3)
        }
    }
}

struct GitHubRepositoryNotice: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if model.gitHub.isLoading {
            GitHubLoading()
        } else {
            GitHubNotices(error: model.gitHub.repositoriesError) { await model.gitHub.load() }
            EmptyState(message: UIText(.githubNoRepositoryChosen), detail: UIText(.githubNoRepositoryChosenHint), symbol: "folder")
        }
    }
}

struct GitHubLoading: View {
    var body: some View {
        HStack { ProgressView().controlSize(.small); Text(UIText(.teamsLoading)).type(Typo.metadata) }
    }
}

struct GitHubBackButton: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Button(UIText(.githubBackToBoard), systemImage: "arrow.left") { model.gitHub.open(.issues) }
            .buttonStyle(WSButtonStyle(variant: .quiet))
            .padding(.bottom, Size.space2)
    }
}

/// Superfície dos blocos de conteúdo da área.
struct GitHubPanel<Content: View>: View {
    var title: UIText?
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: Size.space3) {
            if let title { SectionTitle(text: title) }
            content
        }
        .padding(Size.space4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface()
        .padding(.bottom, Size.space4)
    }
}

/// Texto em Markdown vindo do serviço. A análise fica fora do `body` e da thread principal.
struct RemoteMarkdown: View {
    let text: String
    let empty: UIText
    @State private var blocks: [MarkdownBlock]?

    var body: some View {
        Group {
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(empty).type(Typo.body).foregroundStyle(Palette.textSecondary)
            } else if let blocks {
                MarkdownView(blocks: blocks)
            } else {
                GitHubLoading()
            }
        }
        .task(id: text) {
            let parsed = await Self.parse(text)
            if !Task.isCancelled { blocks = parsed }
        }
    }

    @concurrent private nonisolated static func parse(_ text: String) async -> [MarkdownBlock] { MarkdownParser.parse(text) }
}

/// Labels do repositório como botões de ligar e desligar.
struct LabelPicker: View {
    let available: [IssueLabel]
    @Binding var selection: [String]

    /// Inclui as já escolhidas que não vieram na lista.
    private var names: [String] {
        let known = available.map(\.name)
        return selection.filter { !known.contains($0) } + known
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(UIText(.githubLabels)).type(Typo.label).foregroundStyle(Palette.textSecondary)
            if names.isEmpty {
                Text(UIText(.githubNoLabels)).type(Typo.metadata).foregroundStyle(Palette.textSecondary)
            } else {
                ScrollView {
                    FlowLayout(spacing: Size.space2) {
                        ForEach(names, id: \.self) { name in
                            let on = selection.contains(name)
                            Button { if on { selection.removeAll { $0 == name } } else { selection.append(name) } } label: {
                                Pill(text: .verbatim(name), symbol: on ? "checkmark" : nil, tone: on ? .good : .neutral)
                            }
                            .clickableCursor()
                            .buttonStyle(.plain)
                            .accessibilityLabel(UIText(.githubLabelNamed(name: name)))
                            .accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 96)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Editor de várias linhas com rótulo.
struct LabeledEditor: View {
    let label: UIText
    @Binding var text: String
    var height: CGFloat = 110
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).type(Typo.label).foregroundStyle(Palette.textSecondary)
            TextEditor(text: $text).font(.system(size: 14)).frame(height: height)
                .scrollContentBackground(.hidden).padding(6)
                .background(RoundedRectangle(cornerRadius: Size.radiusControl).fill(Palette.rail))
                .accessibilityLabel(label)
        }
    }
}
