import SwiftUI
import Domain
import Application

extension IssueBoard.Column {
    var label: String {
        switch self {
        case .todo: "A fazer"
        case .active: "Ativo"
        case .done: "Finalizado"
        }
    }
}

/// Quadro do repositório: criar por texto, buscar e acompanhar as issues.
struct IssueBoardView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var area = model.gitHub
        let sessions = model.issuesInSession
        ViewHeader(title: "Issues", subtitle: [area.repository, model.account(AppModel.gitHubID)].compactMap { $0 }.joined(separator: " · ")) {
            Button("Atualizar", systemImage: "arrow.clockwise") { Task { await area.load() } }
                .buttonStyle(WSButtonStyle(variant: .quiet)).disabled(area.isLoading)
        }
        if area.repository == nil {
            GitHubRepositoryNotice()
        } else {
            GitHubNotices(error: area.issuesError) { await area.load() }
            IssueComposer()
            TextField("Buscar por #id, título ou #label…", text: $area.search)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 360)
                .padding(.bottom, Size.space3)
                .accessibilityLabel("Buscar issues")
            if area.isTruncated { hint("Mostrando as 200 issues abertas mais recentes.") }
            if !area.hasIssueLinks { hint("Esta versão do gh não informa quais issues cada PR fecha. Atualize o gh para completar a coluna Ativo.") }
            if !area.hasLoaded && area.isLoading {
                GitHubLoading()
            } else if area.issues.isEmpty {
                if area.issuesError == nil { EmptyState(message: "Este repositório ainda não tem issues.", symbol: "smallcircle.filled.circle") }
            } else {
                let board = area.board(inSession: sessions).matching(area.search)
                if board.isEmpty { EmptyState(message: "Nenhuma issue encontrada.", detail: "Ajuste a busca.") } else { columns(board, sessions) }
            }
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text).type(Typo.metadata).foregroundStyle(Palette.textSecondary).padding(.bottom, Size.space3)
    }

    private func columns(_ board: IssueBoard, _ sessions: Set<Int>) -> some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 10) {
                ForEach(IssueBoard.Column.allCases, id: \.self) { column in
                    let list = board.issues(in: column)
                    LazyVStack(alignment: .leading, spacing: Size.space3) {
                        HStack {
                            Text(column.label).type(Typo.bodyEmphasis).foregroundStyle(Palette.text)
                            Spacer()
                            Text("\(list.count)").type(Typo.metadata).foregroundStyle(Palette.textSecondary)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(column.label), \(list.count) \(list.count == 1 ? "issue" : "issues")")
                        if list.isEmpty { Text("Sem issues.").type(Typo.metadata).foregroundStyle(Palette.textSecondary) }
                        ForEach(list) { issue in
                            IssueCard(issue: issue, hasSession: sessions.contains(issue.number),
                                      pullRequests: model.gitHub.pullRequests(closing: issue.number).filter(\.isOpen).map(\.pullRequest.number))
                        }
                    }
                    .padding(12)
                    .frame(minWidth: 220, maxWidth: 420, minHeight: 168, alignment: .topLeading)
                    .background(RoundedRectangle(cornerRadius: Size.radiusSurface).fill(Palette.sidebar))
                    .overlay(RoundedRectangle(cornerRadius: Size.radiusSurface).stroke(Palette.border, lineWidth: Size.borderWidth))
                }
            }
            // Um ponto de folga para a rolagem não cortar o contorno das colunas.
            .padding(1)
            .padding(.bottom, Size.space3)
            .containerRelativeFrame(.horizontal) { width, _ in max(width, 680) }
        }
    }
}

struct IssueCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    let issue: RepositoryIssue
    let hasSession: Bool
    let pullRequests: [Int]

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space2) {
            Button { model.gitHub.open(.issue(issue.number)) } label: {
                VStack(alignment: .leading, spacing: 7) {
                    Text("#\(issue.number)").type(Typo.metadata).foregroundStyle(Palette.textSecondary)
                    Text(issue.title).type(Typo.bodyEmphasis).foregroundStyle(Palette.text)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    IssueTags(labels: issue.labels.map(\.name), hasSession: hasSession, pullRequests: pullRequests)
                    if !issue.assignees.isEmpty {
                        Text(issue.assignees.joined(separator: ", ")).type(Typo.metadata).foregroundStyle(Palette.textSecondary).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .clickableCursor()
            .buttonStyle(.plain)
            .focusRing()
            .accessibilityLabel("Abrir issue #\(issue.number), \(issue.title)")
            HStack {
                if issue.isOpen { ImplementButton(issue: issue, hasSession: hasSession, variant: .secondary) }
                Spacer(minLength: 0)
                Menu {
                    Button(issue.isOpen ? "Fechar issue" : "Reabrir issue") { model.requestIssueState(issue) }.disabled(model.isGitHubOffline)
                    if let url = issue.url { Button("Abrir no navegador") { openURL(url) } }
                } label: { Image(systemName: "ellipsis") }
                    .clickableCursor()
                    .menuStyle(.borderlessButton).fixedSize()
                    .accessibilityLabel("Ações da issue #\(issue.number)")
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 9).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(Palette.border, lineWidth: Size.borderWidth))
    }
}

struct IssueTags: View {
    let labels: [String]
    var hasSession = false
    var pullRequests: [Int] = []
    var body: some View {
        if hasSession || !pullRequests.isEmpty || !labels.isEmpty {
            FlowLayout(spacing: Size.space1) {
                if hasSession { Pill(text: "Sessão", symbol: "sparkles", tone: .busy) }
                ForEach(pullRequests, id: \.self) { Pill(text: "PR #\($0)", symbol: "arrow.triangle.pull", tone: .busy) }
                ForEach(labels, id: \.self) { Pill(text: $0) }
            }
        }
    }
}

/// Abre a sessão da issue ou cria uma, pedindo o projeto ou a pasta quando preciso.
struct ImplementButton: View {
    @Environment(AppModel.self) private var model
    let issue: RepositoryIssue
    let hasSession: Bool
    var variant: WSButtonVariant = .primary
    @State private var choices: [LocalProject] = []
    @State private var starting = false

    var body: some View {
        Button(hasSession ? "Abrir sessão" : "Implementar", systemImage: hasSession ? "sparkles" : "chevron.left.forwardslash.chevron.right") {
            run { await model.implementIssue(issue) }
        }
        .buttonStyle(WSButtonStyle(variant: variant))
        .disabled(starting)
        .accessibilityLabel("\(hasSession ? "Abrir sessão da" : "Implementar") issue #\(issue.number)")
        .sheet(isPresented: Binding(get: { !choices.isEmpty }, set: { if !$0 { choices = [] } })) {
            ProjectChoiceSheet(repository: issue.repository, projects: choices) { project in
                run { await model.implementIssue(issue, in: project) }
            }
        }
    }

    private func run(_ start: @escaping () async -> ImplementationStart) {
        starting = true
        Task {
            let result = await start()
            starting = false
            switch result {
            case .opened, .failed: break
            case .chooseProject(let projects): choices = projects
            case .needsFolder: chooseFolder()
            }
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Usar pasta"
        panel.message = "Nenhum projeto local é de \(issue.repository). Escolha a pasta do repositório."
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        run { await model.implementIssue(issue, folder: folder) }
    }
}

private struct ProjectChoiceSheet: View {
    @Environment(\.dismiss) private var dismiss
    let repository: String
    let projects: [LocalProject]
    let choose: (LocalProject) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space4) {
            Text("Em qual projeto?").type(Typo.sectionTitle)
            Text("Mais de um projeto local é de \(repository).").type(Typo.body).foregroundStyle(Palette.textSecondary)
            GroupedList {
                ForEach(projects) { project in
                    ListRow(symbol: "folder", title: project.name, detail: project.workingDirectory) { dismiss(); choose(project) }
                }
            }
            HStack {
                Spacer()
                Button("Cancelar") { dismiss() }.buttonStyle(WSButtonStyle()).keyboardShortcut(.cancelAction)
            }
        }
        .padding(Size.space6).frame(width: 480).background(Palette.overlay)
    }
}
