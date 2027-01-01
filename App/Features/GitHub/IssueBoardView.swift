import SwiftUI
import Domain
import Application

private extension IssueBoard.Period {
    var label: UIText {
        switch self {
        case .open: UIText(.githubPeriodOpen)
        case .currentWeek: UIText(.githubPeriodThisWeek)
        case .previousWeek: UIText(.githubPeriodLastWeek)
        case .older: UIText(.githubPeriodOlder)
        }
    }
}

/// Quadro do repositório: criar por texto, buscar e acompanhar as issues.
struct IssueBoardView: View {
    @Environment(AppModel.self) private var model
    @State private var issueType: String?
    @State private var choosingRepository = false

    var body: some View {
        @Bindable var area = model.gitHub
        let sessions = model.issuesInSession
        ViewHeader(title: UIText(.githubIssues), subtitle: .verbatim([area.repository, model.account(AppModel.gitHubID)].compactMap { $0 }.joined(separator: " · "))) {
            Button(UIText(.panelRefresh), systemImage: "arrow.clockwise") { Task { await area.load() } }
                .buttonStyle(WSButtonStyle(variant: .quiet)).disabled(area.isLoading)
        }
        if area.repository == nil {
            GitHubRepositoryNotice()
        } else {
            GitHubNotices(error: area.issuesError) { await area.load() }
            IssueComposer()
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .bottom, spacing: Size.space3) { filters() }
                VStack(alignment: .leading, spacing: Size.space3) { filters() }
            }
            .padding(.bottom, Size.space3)
            .onChange(of: area.repository) { _, _ in issueType = nil }
            .onChange(of: area.issueTypes) { _, types in
                if let issueType, !types.contains(issueType) { self.issueType = nil }
            }
            if area.isTruncated { hint(UIText(.githubIssuesTruncated)) }
            if !area.hasIssueLinks { hint(UIText(.githubOldCli)) }
            if !area.hasLoaded && area.isLoading {
                GitHubLoading()
            } else if area.issues.isEmpty {
                if area.issuesError == nil { EmptyState(message: UIText(.githubNoIssuesYet), symbol: "smallcircle.filled.circle") }
            } else {
                let board = area.board(inSession: sessions).matching(area.search, type: issueType)
                if board.isEmpty { EmptyState(message: UIText(.githubNoIssueFound), detail: UIText(.githubAdjustSearch)) } else { sections(board, sessions) }
            }
        }
    }

    private func hint(_ text: UIText) -> some View {
        Text(text).type(Typo.metadata).foregroundStyle(Palette.textSecondary).padding(.bottom, Size.space3)
    }

    @ViewBuilder private func filters() -> some View {
        @Bindable var area = model.gitHub
        AzureSearchField(placeholder: UIText(.githubIssueSearchPlaceholder), identifier: "github-issues-search", text: $area.search)
            .accessibilityLabel(UIText(.githubSearchIssues))
        FilterLabel(label: UIText(.commonRepository)) {
            Button { choosingRepository = true } label: {
                Label(area.repository.map(UIText.verbatim) ?? UIText(.githubChooseRepository), systemImage: "folder")
                    .lineLimit(1)
            }
            .buttonStyle(WSButtonStyle(variant: .secondary))
            .accessibilityLabel(UIText(.githubIssuesRepository))
            .interfacePopover(isPresented: $choosingRepository) { RepositoryPicker() }
        }
        AzureSelect(label: UIText(.workType), options: [(String?.none, UIText(.workAllTypes))] + area.issueTypes.map { (Optional($0), .verbatim($0)) },
                    selection: $issueType)
            .frame(minWidth: 150, maxWidth: 210)
    }

    private func sections(_ board: IssueBoard, _ sessions: Set<Int>) -> some View {
        let sections = board.sections(now: .now, timeZone: .current)
        let active = Set(board.issues(in: .active).map(\.number))
        return LazyVStack(alignment: .leading, spacing: Size.space3) {
            ForEach(sections, id: \.period) { section in
                if section.period != sections.first?.period { Divider().padding(.vertical, Size.space2) }
                Text(section.period.label)
                    .type(Typo.bodyEmphasis).foregroundStyle(Palette.text)
                    .accessibilityAddTraits(.isHeader)
                ForEach(section.issues) { issue in
                    IssueCard(issue: issue, hasSession: sessions.contains(issue.number),
                              pullRequests: model.gitHub.pullRequests(closing: issue.number).filter(\.isOpen).map(\.pullRequest.number),
                              openStatus: issue.isOpen ? (active.contains(issue.number) ? UIText(.githubActive) : UIText(.dashboardToDo)) : nil)
                }
            }
        }
        .padding(.bottom, Size.space3)
    }

}

struct IssueCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    let issue: RepositoryIssue
    let hasSession: Bool
    let pullRequests: [Int]
    var openStatus: UIText? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space2) {
            Button { model.gitHub.open(.issue(issue.number)) } label: {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: Size.space2) {
                        Text("#\(issue.number)").type(Typo.metadata).foregroundStyle(Palette.textSecondary)
                        if let type = issue.issueType { Pill(text: .verbatim(type)) }
                        if let openStatus { Pill(text: openStatus) }
                    }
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
            .accessibilityLabel(UIText(.githubOpenIssue(number: "\(issue.number)", title: issue.title)))
            HStack {
                if issue.isOpen { ImplementButton(issue: issue, hasSession: hasSession, variant: .secondary) }
                Spacer(minLength: 0)
                Menu {
                    Button(issue.isOpen ? UIText(.githubCloseIssue) : UIText(.githubReopenIssue)) { model.requestIssueState(issue) }.disabled(model.isGitHubOffline)
                    if let url = issue.url { Button(UIText(.panelOpenInBrowser)) { openURL(url) } }
                } label: { Image(systemName: "ellipsis").padding(Size.space1).contentShape(Rectangle()) }
                    .clickableCursor()
                    // `.borderlessButton` refaz o layout sem parar dentro da `LazyVStack` e trava o app.
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    .focusRing()
                    .accessibilityLabel(UIText(.githubIssueActions(number: "\(issue.number)")))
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
                if hasSession { Pill(text: UIText(.conversationSession), symbol: "sparkles", tone: .busy) }
                ForEach(pullRequests, id: \.self) { Pill(text: .verbatim("PR #\($0)"), symbol: "arrow.triangle.pull", tone: .busy) }
                ForEach(labels, id: \.self) { Pill(text: .verbatim($0)) }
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
        Button(hasSession ? UIText(.githubOpenSession) : UIText(.conversationImplement), systemImage: hasSession ? "sparkles" : "chevron.left.forwardslash.chevron.right") {
            run { await model.implementIssue(issue) }
        }
        .buttonStyle(WSButtonStyle(variant: variant))
        .disabled(starting)
        .accessibilityLabel(UIText(hasSession ? .githubOpenIssueSession(number: "\(issue.number)") : .githubImplementIssue(number: "\(issue.number)")))
        .interfaceSheet(isPresented: Binding(get: { !choices.isEmpty }, set: { if !$0 { choices = [] } })) {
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
        panel.prompt = model.text(UIText(.githubUseFolder))
        panel.message = model.text(UIText(.githubNoLocalProject(repository: issue.repository)))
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
            Text(UIText(.githubWhichProject)).type(Typo.sectionTitle)
            Text(UIText(.githubManyLocalProjects(repository: repository))).type(Typo.body).foregroundStyle(Palette.textSecondary)
            GroupedList {
                ForEach(projects) { project in
                    ListRow(symbol: "folder", title: .verbatim(project.name), detail: .verbatim(project.workingDirectory)) { dismiss(); choose(project) }
                }
            }
            HStack {
                Spacer()
                Button(UIText(.commonCancel)) { dismiss() }.buttonStyle(WSButtonStyle()).keyboardShortcut(.cancelAction)
            }
        }
        .padding(Size.space6).frame(width: 480).background(Palette.overlay)
    }
}
