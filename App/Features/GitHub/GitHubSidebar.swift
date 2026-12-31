import SwiftUI
import Domain
import Application

/// Painel lateral da área do GitHub, no lugar do painel de sessões.
struct GitHubSidebar: View {
    @Environment(AppModel.self) private var model
    @State private var choosingRepository = false
    @State private var newPullRequest = false

    var body: some View {
        let area = model.gitHub
        let sessions = model.gitHubSessions
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Size.space2) {
                Text(UIText(.githubName)).font(.system(size: 20, weight: .bold)).accessibilityAddTraits(.isHeader)
                Spacer()
                IconButton(symbol: "sidebar.left", label: UIText(.githubHidePanel), size: 28) {
                    model.updatePreferences { $0.sidebarCollapsed = true }
                }
            }
            .padding(.leading, Size.space4)
            .padding(.trailing, Size.space1)
            .padding(.bottom, Size.space4)
            .frame(maxWidth: .infinity, minHeight: 96, alignment: .bottomLeading)
            .overlay(alignment: .bottom) { Rectangle().fill(Palette.separator).frame(height: 1) }

            repositoryButton(area.repository)
                .padding(Size.space2)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    SidebarRow(symbol: "smallcircle.filled.circle", title: UIText(.githubIssues), detail: nil,
                               count: area.hasLoaded ? area.issues.filter(\.isOpen).count : nil, isSelected: area.page == .issues) { area.open(.issues) }
                    SidebarRow(symbol: "play", title: UIText(.githubActions), detail: nil, isSelected: area.page == .actions) { area.open(.actions) }

                    header(UIText(.commonPullRequests), count: area.pullRequests.filter(\.isOpen).count) {
                        IconButton(symbol: "plus", label: UIText(.githubNewPullRequest), size: 24, tint: Palette.text) { newPullRequest = true }
                            .disabled(area.repository == nil || model.isGitHubOffline)
                    }
                    if let error = area.pullRequestsError {
                        note(UIText(error))
                    } else if area.hasLoaded && area.pullRequests.isEmpty {
                        note(UIText(.githubNoPullRequests))
                    }
                    ForEach(area.pullRequests) { item in
                        let pr = item.pullRequest
                        SidebarRow(symbol: "arrow.triangle.pull", title: .verbatim("#\(pr.number) · \(pr.title)"),
                                   detail: .joined([pr.stateLabel, pr.sourceBranch.map(UIText.verbatim)] + item.closes.map { UIText(.githubIssueNumber(issue: "\($0)")) }),
                                   isSelected: area.page == .pullRequest(pr.number)) { area.open(.pullRequest(pr.number)) }
                    }

                    header(UIText(.githubLinkedSessions), count: sessions.count) { EmptyView() }
                    if sessions.isEmpty { note(UIText(.githubNoLinkedSessions)) }
                    ForEach(sessions) { session in LinkedSessionRow(session: session) }
                }
                .padding(.horizontal, 7)
                .padding(.bottom, Size.space3)
            }
        }
        // A largura do painel muda na hora; só o conteúdo surge.
        .entrance(key: PanelEntrance.sidebar, lift: 0)
        .background(Palette.sidebar)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(UIText(.githubPanel))
        .interfaceSheet(isPresented: $newPullRequest) {
            PullRequestForm(connector: AppModel.gitHubID, repositories: model.gitHubRepositories, initial: area.repository)
        }
    }

    private func repositoryButton(_ repository: String?) -> some View {
        Button { choosingRepository = true } label: {
            HStack(spacing: Size.space2) {
                Image(systemName: "folder").foregroundStyle(Palette.textSecondary)
                Text(repository.map(UIText.verbatim) ?? UIText(.githubChooseRepository)).type(Typo.label).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 10)).foregroundStyle(Palette.textSecondary)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: Size.controlHeight)
            .background(RoundedRectangle(cornerRadius: Size.radiusControl).fill(Palette.rail))
            .overlay(RoundedRectangle(cornerRadius: Size.radiusControl).strokeBorder(Palette.border.opacity(0.7)))
            .contentShape(Rectangle())
        }
        .clickableCursor()
        .buttonStyle(.plain)
        .focusRing()
        .help(repository.map(UIText.verbatim) ?? UIText(.githubChooseRepository))
        .accessibilityLabel(UIText(.commonRepository))
        .accessibilityValue(repository.map(UIText.verbatim) ?? UIText(.githubNoRepository))
        .interfacePopover(isPresented: $choosingRepository, arrowEdge: .bottom) { RepositoryPicker() }
    }

    private func header<Action: View>(_ title: UIText, count: Int, @ViewBuilder action: () -> Action) -> some View {
        HStack {
            Text(title).type(Typo.caption).foregroundStyle(Palette.textSecondary).accessibilityAddTraits(.isHeader)
            Text("\(count)").type(Typo.caption).foregroundStyle(Palette.textSecondary)
            Spacer()
            action()
        }
        .frame(minHeight: 24)
        .padding(.horizontal, Size.space2)
        .padding(.top, Size.space3)
    }

    private func note(_ text: UIText) -> some View {
        Text(text).type(Typo.metadata).foregroundStyle(Palette.textSecondary).padding(.horizontal, Size.space2).padding(.vertical, 4)
    }
}

private struct SidebarRow: View {
    let symbol: String
    let title: UIText
    let detail: UIText?
    var count: Int?
    let isSelected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Size.space2) {
                Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(Palette.textSecondary).frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).type(Typo.label).foregroundStyle(Palette.text).lineLimit(1)
                    if let detail { Text(detail).type(Typo.caption).foregroundStyle(Palette.textSecondary).lineLimit(1) }
                }
                Spacer(minLength: 0)
                if let count { Text("\(count)").type(Typo.metadata).foregroundStyle(Palette.textSecondary) }
            }
            .padding(.horizontal, Size.space2)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 9).fill(isSelected ? Palette.selection : hovering ? Palette.hover : .clear))
            .contentShape(Rectangle())
        }
        .clickableCursor()
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .focusRing(radius: 9)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityValue(UIText.joined([count.map { .verbatim("\($0)") }, detail], separator: ", "))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct LinkedSessionRow: View {
    @Environment(AppModel.self) private var model
    let session: AgentSession

    var body: some View {
        let issue = session.linkedIssue
        SidebarRow(symbol: session.status.isActive ? "circle.dashed" : "sparkles", title: UIText(session.titleText),
                   detail: .joined([session.status.label, issue.map { .verbatim($0.title) }]),
                   isSelected: false) { model.openSession(session.id) }
    }
}

/// Lista com busca. Aceita também `dono/repo` digitado, porque o `gh` só lista os repositórios da própria conta.
struct RepositoryPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    private var typed: String? {
        let text = search.trimmingCharacters(in: .whitespaces)
        guard text.wholeMatch(of: /[A-Za-z0-9_.\-]+\/[A-Za-z0-9_.\-]+/) != nil,
              !model.gitHubRepositories.contains(where: { $0.scope.lowercased() == text.lowercased() }) else { return nil }
        return text
    }

    var body: some View {
        let list = model.gitHubRepositories.filter { search.isEmpty || $0.scope.localizedCaseInsensitiveContains(search.trimmingCharacters(in: .whitespaces)) }
        VStack(alignment: .leading, spacing: Size.space2) {
            TextField(UIText(.githubRepositorySearchPlaceholder), text: $search)
                .textFieldStyle(.roundedBorder)
                .onSubmit { if let scope = typed ?? list.first?.scope { choose(scope) } }
                .accessibilityLabel(UIText(.githubSearchRepository))
            if let error = model.gitHub.repositoriesError { Text(error).type(Typo.metadata).foregroundStyle(Palette.warning) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if let typed { row(typed, symbol: "plus", title: UIText(.githubOpenRepository(typed: typed))) }
                    ForEach(list) { row($0.scope, symbol: $0.isPrivate ? "lock" : "folder", title: .verbatim($0.scope)) }
                    if list.isEmpty && typed == nil { EmptyState(message: UIText(.githubNoRepositoryFound)) }
                }
            }
            .frame(height: 260)
        }
        .padding(Size.space3)
        .frame(width: 320)
    }

    private func row(_ scope: String, symbol: String, title: UIText) -> some View {
        SidebarRow(symbol: symbol, title: title, detail: nil, isSelected: scope == model.gitHub.repository) { choose(scope) }
    }

    private func choose(_ scope: String) {
        model.gitHub.select(repository: scope)
        dismiss()
    }
}

extension PullRequest {
    var stateLabel: UIText {
        switch state {
        case .open: UIText(.githubStateOpen)
        case .draft: UIText(.dashboardDraft)
        case .merged: UIText(.dashboardMerged)
        case .closed: UIText(.githubStateClosed)
        }
    }
}
