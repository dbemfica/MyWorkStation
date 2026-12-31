import SwiftUI
import Domain
import Application
import Adapters

/// Quadro de itens de trabalho em colunas por estado (Azure Boards), seguindo o protótipo.
struct BoardsView: View {
    enum Filter: String, Hashable { case all, assigned }

    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    let connector: ConnectorID
    let title: UIText
    @State private var filter: Filter = .assigned
    @State private var search = ""
    /// Tudo o que foi lido; `board` é a parte do projeto escolhido.
    @State private var loaded = WorkBoard()
    @State private var board = WorkBoard()
    @State private var projects: [String] = []
    @State private var selectedProject: String?
    @State private var error: AppText?
    @State private var loading = false
    @State private var newItem = false
    @State private var editing: WorkItem?

    private var account: String? { model.account(connector) }
    private var project: String? { model.connectors.states[connector]?.details?.project }
    private var isOffline: Bool { if case .offline = model.connectors.states[connector] { true } else { false } }
    private func port<P>(_ type: P.Type) -> P? { model.composition.port(connector, type) }

    private var visible: [WorkItem] { board.items(matching: search) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ViewHeader(title: title, subtitle: .verbatim([project ?? model.displayName(connector), account]
                .compactMap { $0 }.joined(separator: " · "))) {
                Button(UIText(.panelRefresh), systemImage: "arrow.clockwise") { Task { await load() } }
                    .buttonStyle(WSButtonStyle(variant: .quiet)).disabled(loading)
                Button(UIText(.workNewItem), systemImage: "plus") { newItem = true }
                    .buttonStyle(WSButtonStyle(variant: .primary)).disabled(isOffline)
            }
            if port((any BoardPort).self) != nil {
                SegmentedFilters(options: [(Filter.all, UIText(.workAll)), (Filter.assigned, UIText(.workAssignedToMe))], selection: $filter)
            }
            if project == nil && projects.count > 1 {
                ProjectPicker(projects: projects, allLabel: UIText(.workAllProjects), selection: $selectedProject)
            }
            TextField(UIText(.workSearchBoardPlaceholder), text: $search)
                .textFieldStyle(.plain).type(Typo.body)
                .padding(.horizontal, Size.space3).frame(height: Size.controlHeight)
                .background(RoundedRectangle(cornerRadius: Size.radiusControl).fill(Palette.rail))
                .overlay(RoundedRectangle(cornerRadius: Size.radiusControl).stroke(Palette.border, lineWidth: Size.borderWidth))
                .frame(maxWidth: 360)
                .accessibilityLabel(UIText(.workSearchBoard))
                .padding(.bottom, Size.space4)
            if isOffline {
                InlineNotice(tone: .warning, title: UIText(.commonOffline), detail: UIText(.workOfflineHint)) {}
                    .padding(.bottom, Size.space3)
            }
            if let error {
                InlineNotice(tone: .warning, title: UIText(.teamsUpdateFailed), detail: UIText(error)) {
                    Button(UIText(.conversationTryAgain)) { Task { await load() } }.buttonStyle(WSButtonStyle(variant: .link))
                }
                .padding(.bottom, Size.space3)
            }
            if loaded.items.count >= WorkBoard.maximumItems {
                Text(UIText { [maximumItems = UIText.number(WorkBoard.maximumItems)] text in .workItemsTruncated(maximumItems: text(maximumItems)) })
                    .type(Typo.metadata).foregroundStyle(Palette.textSecondary).padding(.bottom, Size.space3)
            }
            if loading && loaded.items.isEmpty {
                HStack { ProgressView().controlSize(.small); Text(UIText(.teamsLoading)).type(Typo.metadata) }
            } else if board.columns.isEmpty && !loading {
                EmptyState(message: filter == .assigned ? UIText(.workNothingAssigned) : UIText(.workNoOpenItems),
                           symbol: "rectangle.split.3x1")
            } else {
                columnsView
            }
        }
        .task(id: TaskKey(filter: filter, token: model.workRefreshToken)) { await load() }
        .interfaceSheet(isPresented: $newItem) {
            WorkItemForm(connector: connector, scopes: formScopes, initial: project ?? selectedProject ?? loaded.items.first?.scope,
                         kinds: Dictionary(grouping: loaded.items, by: \.scope).mapValues { Array(Set($0.map(\.kind))).sorted() })
        }
        .onChange(of: selectedProject) { board = loaded.only(selectedProject) }
        .interfaceSheet(item: $editing) { WorkItemEditForm(connector: connector, item: $0) }
    }

    struct TaskKey: Hashable { let filter: Filter; let token: Int }

    private var formScopes: [String] { project.map { [$0] } ?? (projects.isEmpty ? loaded.scopes : projects) }

    private var columnsView: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 10) {
                ForEach(board.columns, id: \.self) { column in
                    let list = visible.filter { $0.state == column }
                    VStack(alignment: .leading, spacing: Size.space3) {
                        HStack {
                            Text(WorkBoard.stateLabel(column)).type(Typo.bodyEmphasis).foregroundStyle(Palette.text)
                            Spacer()
                            Text("\(list.count)").type(Typo.metadata).foregroundStyle(Palette.textSecondary)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(UIText { [count = list.count, state = WorkBoard.stateLabel(column)] text in .workColumnSpoken(count: count, state: text(state)) })
                        if list.isEmpty {
                            Text(UIText(.workNoItems)).type(Typo.metadata).foregroundStyle(Palette.textSecondary)
                        }
                        ForEach(list) { card($0) }
                    }
                    .padding(12)
                    .frame(minWidth: 220, maxWidth: 320, minHeight: 168, alignment: .topLeading)
                    .background(RoundedRectangle(cornerRadius: Size.radiusSurface).fill(Palette.sidebar))
                    .overlay(RoundedRectangle(cornerRadius: Size.radiusSurface).stroke(Palette.border, lineWidth: Size.borderWidth))
                }
            }
            .padding(.bottom, Size.space3)
        }
    }

    private func card(_ item: WorkItem) -> some View {
        HStack(alignment: .top, spacing: Size.space2) {
            Button { if let url = item.url { openURL(url) } } label: {
                VStack(alignment: .leading, spacing: 7) {
                    Text("#\(item.number) · \(item.title)").type(Typo.bodyEmphasis).foregroundStyle(Palette.text)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Text(UIText.joined([.verbatim(item.kind)] + projectLabel(item) + [item.assignee.map(UIText.verbatim) ?? UIText(.workUnassigned)]
                        + item.labels.map(UIText.verbatim)))
                        .type(Typo.metadata).foregroundStyle(Palette.textSecondary).lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .clickableCursor()
            .buttonStyle(.plain)
            .accessibilityLabel(UIText.joined([.verbatim("#\(item.number) \(item.title)"), .verbatim(item.kind), UIText(WorkBoard.stateLabel(item.state))]
                                + projectLabel(item), separator: ", "))
            Menu {
                let states = board.states(for: item)
                Menu(UIText(.workMoveTo)) {
                    ForEach(states.filter { $0 != item.state }, id: \.self) { s in
                        Button(UIText(WorkBoard.stateLabel(s))) {
                            change(item, .setState(s), AppText("work.moveItem", "Mover #\(item.number) para \(WorkBoard.stateLabel(s))", "\(item.number)", WorkBoard.stateLabel(s)))
                        }
                    }
                }
                if item.isOpen { Button(UIText(.workComplete)) { change(item, .close, AppText("work.completeItem", "Concluir #\(item.number)", "\(item.number)")) } }
                else { Button(UIText(.workReopen)) { change(item, .reopen, AppText("work.reopenItem", "Reabrir #\(item.number)", "\(item.number)")) } }
                Button(UIText(.workEditTitleMenu)) { editing = item }
                if let url = item.url { Button(UIText(.panelOpenInBrowser)) { openURL(url) } }
            } label: { Image(systemName: "ellipsis") }
                .clickableCursor()
                .menuStyle(.borderlessButton).fixedSize()
                .disabled(isOffline)
                .accessibilityLabel(UIText(.workItemActions(number: "\(item.number)")))
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 9).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(Palette.border, lineWidth: Size.borderWidth))
    }

    /// O projeto só aparece no cartão quando o quadro mistura vários.
    private func projectLabel(_ item: WorkItem) -> [UIText] { board.scopes.count > 1 ? [.verbatim(item.scope)] : [] }

    private func load() async {
        guard port((any WorkItemsPort).self) != nil else { return }
        loading = true
        defer { loading = false }
        do {
            let result = try await model.loadBoard(on: connector, onlyAssigned: filter == .assigned)
            let known = project == nil ? try await model.loadProjects(on: connector) : []
            guard !Task.isCancelled else { return }
            loaded = result
            projects = known
            if let selectedProject, !known.contains(selectedProject) { self.selectedProject = nil }
            board = result.only(selectedProject)
            error = nil
        } catch {
            guard !Task.isCancelled else { return }
            self.error = WorkErrorText.describe(error)
        }
    }

    private func change(_ item: WorkItem, _ change: WorkItemChange, _ title: AppText) {
        model.requestChange(of: item, change, title: title, on: connector)
    }
}

/// Novo item de trabalho com tipo do processo do projeto.
struct WorkItemForm: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let connector: ConnectorID
    let scopes: [String]
    let initial: String?
    /// Tipos já vistos em cada projeto.
    let kinds: [String: [String]]
    @State private var scope = ""
    @State private var kind = "Task"
    @State private var title = ""
    @State private var bodyText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space4) {
            Text(UIText(.workNewItem)).type(Typo.sectionTitle)
            if scopes.count > 1 {
                Picker(UIText(.workProject), selection: $scope) { ForEach(scopes, id: \.self) { Text($0).tag($0) } }.clickableCursor()
            }
            LabeledField(label: UIText(.workType), help: UIText(.workTypeHelp), placeholder: .verbatim("Task"), text: $kind)
            LabeledField(label: UIText(.githubFieldTitle), placeholder: UIText(.workItemSummary), text: $title)
            VStack(alignment: .leading, spacing: 6) {
                Text(UIText(.githubFieldDescription)).type(Typo.label).foregroundStyle(Palette.textSecondary)
                TextEditor(text: $bodyText).font(.system(size: 14)).frame(height: 110)
                    .scrollContentBackground(.hidden).padding(6)
                    .background(RoundedRectangle(cornerRadius: Size.radiusControl).fill(Palette.rail))
                    .accessibilityLabel(UIText(.githubFieldDescription))
            }
            HStack {
                Spacer()
                Button(UIText(.commonCancel)) { dismiss() }.buttonStyle(WSButtonStyle()).keyboardShortcut(.cancelAction)
                Button(UIText(.githubReviewAndCreate)) { submit() }.buttonStyle(WSButtonStyle(variant: .primary))
                    .disabled(scope.isEmpty || kind.trimmingCharacters(in: .whitespaces).isEmpty
                              || title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(Size.space6).frame(width: 520).background(Palette.overlay)
        .onAppear { scope = initial ?? scopes.first ?? "" }
        .onChange(of: scope) { if let first = kinds[scope]?.first { kind = first } }
    }

    private func submit() {
        guard let port = model.composition.port(connector, (any WorkItemsPort).self) else { return }
        let draft = WorkItemDraft(scope: scope, title: title, body: bodyText, kind: kind.trimmingCharacters(in: .whitespaces))
        model.operations.request(OperationRequest(kind: "create-work-item", title: AppText("work.createItem", "Criar \(draft.kind)", draft.kind), target: scope,
                                                  account: model.account(connector), detail: .verbatim("“\(title)”")) {
            do { _ = try await port.createWorkItem(draft); return .confirmed }
            catch CommandError.timedOut { return .unknown }
            catch { return .recoverableFailure(WorkErrorText.describe(error)) }
        })
        dismiss()
    }
}

/// Edição de título com verificação de conflito pela revisão lida.
struct WorkItemEditForm: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let connector: ConnectorID
    let item: WorkItem
    @State private var title = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space4) {
            Text(UIText(.workEditItem(number: "\(item.number)"))).type(Typo.sectionTitle)
            LabeledField(label: UIText(.githubFieldTitle), placeholder: .verbatim(item.title), text: $title)
            HStack {
                Spacer()
                Button(UIText(.commonCancel)) { dismiss() }.buttonStyle(WSButtonStyle()).keyboardShortcut(.cancelAction)
                Button(UIText(.githubReviewAndSave)) { submit() }.buttonStyle(WSButtonStyle(variant: .primary))
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || title == item.title)
            }
        }
        .padding(Size.space6).frame(width: 480).background(Palette.overlay)
        .onAppear { title = item.title }
    }

    private func submit() {
        guard let port = model.composition.port(connector, (any WorkItemsPort).self) else { return }
        let newTitle = title
        model.operations.request(OperationRequest(kind: "edit-\(item.id)", title: AppText("work.editItem", "Editar #\(item.number)", "\(item.number)"), target: item.id,
                                                  account: model.account(connector), detail: AppText("work.newTitle", "Novo título: “\(newTitle)”", newTitle)) {
            do { _ = try await port.change(item, .edit(title: newTitle, body: nil)); return .confirmed }
            catch CommandError.timedOut { return .unknown }
            catch { return .recoverableFailure(WorkErrorText.describe(error)) }
        })
        dismiss()
    }
}
