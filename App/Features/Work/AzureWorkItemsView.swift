import SwiftUI
import Domain
import Application

/// Itens do Azure Boards atribuídos à pessoa, em lista, com busca, tipo e detalhes (`azure.html`).
struct AzureWorkItemsView: View {
    @Environment(AppModel.self) private var model
    let connector: ConnectorID
    @State private var board = WorkBoard()
    @State private var search = ""
    @State private var kind: String?
    @State private var project: String?
    @State private var projects: [String] = []
    @State private var typesByProject: [String: [String]] = [:]

    private var kinds: [String] {
        let catalog = project.map { typesByProject[$0] ?? [] } ?? typesByProject.values.flatMap { $0 }
        return Set(catalog + board.items.filter { project == nil || $0.scope == project }.map(\.kind))
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
    @State private var error: AppText?
    @State private var loading = true
    @State private var isNarrow = false

    private var isOffline: Bool { if case .offline = model.connectors.states[connector] { true } else { false } }

    var body: some View {
        @Bindable var model = model
        let sections = board.assignedSections(scope: project, kind: kind, search: search,
                                              now: .now, timeZone: .current)
        let count = sections.reduce(0) { $0 + $1.items.count }
        VStack(alignment: .leading, spacing: 0) {
            AzureHeader(source: .verbatim("Azure Boards"), symbol: "rectangle.split.3x1", title: UIText(.commonWorkItems), subtitle: UIText(.workAssignedToMeHint)) {}
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .bottom, spacing: Size.space3) { filters(compact: false) }
                VStack(alignment: .leading, spacing: Size.space3) { filters(compact: true) }
            }
            .padding(.bottom, Size.space5)
            notices
            if loading && board.items.isEmpty {
                HStack { ProgressView().controlSize(.small); Text(UIText(.teamsLoading)).type(Typo.metadata) }
            } else if !board.items.isEmpty || error == nil {
                AzureCount(text: UIText(.workItemCount(count: count)))
                if count == 0 {
                    Text(board.items.isEmpty ? UIText(.workNothingAssigned) : UIText(.workNoItemFound))
                        .type(Typo.body).foregroundStyle(Palette.textSecondary)
                        .frame(maxWidth: .infinity).padding(Size.space6)
                }
                LazyVStack(spacing: Size.space2) {
                    ForEach(sections, id: \.period) { section in
                        if section.period != sections.first?.period {
                            Divider().padding(.vertical, Size.space2)
                        }
                        Text(title(for: section.period))
                            .type(Typo.bodyEmphasis)
                            .foregroundStyle(Palette.textEmphasis)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(section.items) { item in
                            WorkItemCard(item: item, phase: board.phase(of: item), isNarrow: isNarrow) {
                                model.openWorkItem = OpenWorkItem(item: item, states: board.states(for: item))
                            }
                        }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(UIText(.workAssignedToMeHint))
            }
        }
        .onGeometryChange(for: Bool.self, of: { $0.size.width < 520 }) { isNarrow = $0 }
        .onChange(of: project) { _, _ in resetKind() }
        .task(id: model.workRefreshToken) { await load() }
        .interfaceSheet(item: $model.openWorkItem) { AzureWorkItemDetailView(connector: connector, open: $0, isOffline: isOffline) }
    }

    @ViewBuilder private func filters(compact: Bool) -> some View {
        AzureSearchField(placeholder: UIText(.workTitleOrId), identifier: "azure-items-search", text: $search)
        AzureSelect(label: UIText(.workProject), options: [(String?.none, UIText(.workAllProjects))] + projects.map { (Optional($0), .verbatim($0)) }, selection: $project)
            .frame(width: compact ? nil : 180)
        AzureSelect(label: UIText(.workType), options: [(String?.none, UIText(.workAllTypes))] + kinds.map { (Optional($0), .verbatim($0)) }, selection: $kind)
            .frame(width: compact ? nil : 180)
    }

    private func resetKind() {
        if let kind, !kinds.contains(kind) { self.kind = nil }
    }

    private func title(for period: AssignedWorkPeriod) -> UIText {
        switch period {
        case .open: UIText(.workPeriodOpen)
        case .currentWeek: UIText(.workPeriodThisWeek)
        case .previousWeek: UIText(.workPeriodLastWeek)
        case .older: UIText(.workPeriodOlder)
        }
    }

    @ViewBuilder private var notices: some View {
        if isOffline {
            InlineNotice(tone: .warning, title: UIText(.commonOffline), detail: UIText(.workOfflineHint))
                .padding(.bottom, Size.space3)
        }
        if let error {
            InlineNotice(tone: .warning, title: UIText(.teamsUpdateFailed), detail: UIText(error)) {
                Button(UIText(.conversationTryAgain)) { Task { await load() } }.buttonStyle(WSButtonStyle(variant: .link))
            }
            .padding(.bottom, Size.space3)
        }
        if board.items.count >= WorkBoard.maximumItems {
            Text(UIText { [maximumItems = UIText.number(WorkBoard.maximumItems)] text in .workItemsTruncated(maximumItems: text(maximumItems)) })
                .type(Typo.metadata).foregroundStyle(Palette.textSecondary).padding(.bottom, Size.space3)
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            let result = try await model.loadBoard(on: connector, onlyAssigned: true, includesCompleted: true)
            guard !Task.isCancelled else { return }
            board = result
            projects = result.scopes
            let available = try await model.loadProjects(on: connector)
            guard !Task.isCancelled else { return }
            projects = Set(available + result.scopes).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            if let project, !projects.contains(project) { self.project = nil }
            var catalogs: [String: [String]] = [:]
            var catalogError: AppText?
            for project in projects {
                do { catalogs[project] = try await model.loadWorkItemTypes(in: project, on: connector) }
                catch { catalogError = WorkErrorText.describe(error) }
                guard !Task.isCancelled else { return }
            }
            typesByProject = catalogs
            resetKind()
            error = catalogError
        } catch {
            guard !Task.isCancelled else { return }
            self.error = WorkErrorText.describe(error)
        }
    }
}

private struct WorkItemCard: View {
    let item: WorkItem
    let phase: WorkItemPhase?
    let isNarrow: Bool
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Button(action: action) {
            HStack(spacing: Size.space4) {
                VStack(alignment: .leading, spacing: Size.space1) {
                    Text(item.title).type(Typo.bodyEmphasis).foregroundStyle(Palette.textEmphasis)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: Size.space2) {
                        WorkItemKindLabel(item: item).layoutPriority(1)
                        Text("·")
                        Text(item.scope).lineLimit(1)
                    }
                    .type(Typo.metadata).foregroundStyle(Palette.textSecondary)
                    if !item.labels.isEmpty { WorkItemTags(tags: item.labels, limit: 6).padding(.top, 2) }
                    if isNarrow { badge.padding(.top, 2) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !isNarrow { badge }
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.textSecondary)
                    .frame(width: Size.iconSmall)
            }
            .padding(.horizontal, Size.space4).padding(.vertical, Size.space3)
            .frame(minHeight: Size.workItemMinHeight)
            .background(shape.fill(hovering ? Palette.hover : Palette.surface))
            .overlay(shape.strokeBorder(contrast == .increased ? Palette.border : hovering ? Palette.componentBorder : Palette.separator,
                                        lineWidth: Size.borderWidth))
            .contentShape(shape)
        }
        .clickableCursor()
        .buttonStyle(PressFeedbackStyle())
        .focusRing(radius: Size.radiusCard)
        .onHover { hovering = $0 }
        .accessibilityLabel("#\(item.number) \(item.title), \(item.kind), \(item.state), \(item.scope)")
        .accessibilityValue(WorkItemTags.spoken(item.labels))
        .accessibilityHint(UIText(.workOpensDetails))
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Size.radiusCard) }
    private var badge: some View { WorkItemStateBadge(state: item.state, phase: phase) }
}
