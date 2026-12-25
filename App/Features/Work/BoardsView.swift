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
    let title: String
    @State private var filter: Filter = .assigned
    @State private var search = ""
    /// Tudo o que foi lido; `board` é a parte do projeto escolhido.
    @State private var loaded = WorkBoard()
    @State private var board = WorkBoard()
    @State private var projects: [String] = []
    @State private var selectedProject: String?
    @State private var error: String?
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
            ViewHeader(title: title, subtitle: [project ?? model.displayName(connector), account]
                .compactMap { $0 }.joined(separator: " · ")) {
                Button("Atualizar", systemImage: "arrow.clockwise") { Task { await load() } }
                    .buttonStyle(WSButtonStyle(variant: .quiet)).disabled(loading)
                Button("Novo item", systemImage: "plus") { newItem = true }
                    .buttonStyle(WSButtonStyle(variant: .primary)).disabled(isOffline)
            }
            if port((any BoardPort).self) != nil {
                SegmentedFilters(options: [(Filter.all, "Todos"), (Filter.assigned, "Atribuídos a mim")], selection: $filter)
            }
            if project == nil && projects.count > 1 {
                ProjectPicker(projects: projects, allLabel: "Todos os projetos", selection: $selectedProject)
            }
            TextField("Buscar no quadro…", text: $search)
                .textFieldStyle(.plain).type(Typo.body)
                .padding(.horizontal, Size.space3).frame(height: Size.controlHeight)
                .background(RoundedRectangle(cornerRadius: Size.radiusControl).fill(Palette.rail))
                .overlay(RoundedRectangle(cornerRadius: Size.radiusControl).stroke(Palette.border, lineWidth: Size.borderWidth))
                .frame(maxWidth: 360)
                .accessibilityLabel("Buscar no quadro")
                .padding(.bottom, Size.space4)
            if isOffline {
                InlineNotice(tone: .warning, title: "Offline", detail: "Mostrando o último resultado. Ações remotas ficam desabilitadas até reconectar.") {}
                    .padding(.bottom, Size.space3)
            }
            if let error {
                InlineNotice(tone: .warning, title: "Não foi possível atualizar", detail: error) {
                    Button("Tentar novamente") { Task { await load() } }.buttonStyle(WSButtonStyle(variant: .link))
                }
                .padding(.bottom, Size.space3)
            }
            if loaded.items.count >= WorkBoard.maximumItems {
                Text("Mostrando os \(WorkBoard.maximumItems.formatted()) itens alterados mais recentemente.")
                    .type(Typo.metadata).foregroundStyle(Palette.textSecondary).padding(.bottom, Size.space3)
            }
            if loading && loaded.items.isEmpty {
                HStack { ProgressView().controlSize(.small); Text("Carregando…").type(Typo.metadata) }
            } else if board.columns.isEmpty && !loading {
                EmptyState(message: filter == .assigned ? "Nenhum item atribuído a você." : "Nenhum item aberto.",
                           symbol: "rectangle.split.3x1")
            } else {
                columnsView
            }
        }
        .task(id: TaskKey(filter: filter, token: model.workRefreshToken)) { await load() }
        .sheet(isPresented: $newItem) {
            WorkItemForm(connector: connector, scopes: formScopes, initial: project ?? selectedProject ?? loaded.items.first?.scope,
                         kinds: Dictionary(grouping: loaded.items, by: \.scope).mapValues { Array(Set($0.map(\.kind))).sorted() })
        }
        .onChange(of: selectedProject) { board = loaded.only(selectedProject) }
        .sheet(item: $editing) { WorkItemEditForm(connector: connector, item: $0) }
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
                        .accessibilityLabel("\(WorkBoard.stateLabel(column)), \(list.count) \(list.count == 1 ? "item" : "itens")")
                        if list.isEmpty {
                            Text("Sem itens.").type(Typo.metadata).foregroundStyle(Palette.textSecondary)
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
                    Text(([item.kind] + projectLabel(item) + [item.assignee ?? "Sem responsável"] + item.labels).joined(separator: " · "))
                        .type(Typo.metadata).foregroundStyle(Palette.textSecondary).lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .clickableCursor()
            .buttonStyle(.plain)
            .accessibilityLabel((["#\(item.number) \(item.title)", item.kind, WorkBoard.stateLabel(item.state)] + projectLabel(item)).joined(separator: ", "))
            Menu {
                let states = board.states(for: item)
                Menu("Mover para") {
                    ForEach(states.filter { $0 != item.state }, id: \.self) { s in
                        Button(WorkBoard.stateLabel(s)) { change(item, .setState(s), "Mover #\(item.number) para \(WorkBoard.stateLabel(s))") }
                    }
                }
                if item.isOpen { Button("Concluir") { change(item, .close, "Concluir #\(item.number)") } }
                else { Button("Reabrir") { change(item, .reopen, "Reabrir #\(item.number)") } }
                Button("Editar título…") { editing = item }
                if let url = item.url { Button("Abrir no navegador") { openURL(url) } }
            } label: { Image(systemName: "ellipsis") }
                .clickableCursor()
                .menuStyle(.borderlessButton).fixedSize()
                .disabled(isOffline)
                .accessibilityLabel("Ações do item #\(item.number)")
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 9).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(Palette.border, lineWidth: Size.borderWidth))
    }

    /// O projeto só aparece no cartão quando o quadro mistura vários.
    private func projectLabel(_ item: WorkItem) -> [String] { board.scopes.count > 1 ? [item.scope] : [] }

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

    private func change(_ item: WorkItem, _ change: WorkItemChange, _ title: String) {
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
            Text("Novo item").type(Typo.sectionTitle)
            if scopes.count > 1 {
                Picker("Projeto", selection: $scope) { ForEach(scopes, id: \.self) { Text($0).tag($0) } }.clickableCursor()
            }
            LabeledField(label: "Tipo", help: "Tipo do processo do projeto, como Task, Bug ou User Story.", placeholder: "Task", text: $kind)
            LabeledField(label: "Título", placeholder: "Resumo do trabalho", text: $title)
            VStack(alignment: .leading, spacing: 6) {
                Text("Descrição").type(Typo.label).foregroundStyle(Palette.textSecondary)
                TextEditor(text: $bodyText).font(.system(size: 14)).frame(height: 110)
                    .scrollContentBackground(.hidden).padding(6)
                    .background(RoundedRectangle(cornerRadius: Size.radiusControl).fill(Palette.rail))
                    .accessibilityLabel("Descrição")
            }
            HStack {
                Spacer()
                Button("Cancelar") { dismiss() }.buttonStyle(WSButtonStyle()).keyboardShortcut(.cancelAction)
                Button("Revisar e criar") { submit() }.buttonStyle(WSButtonStyle(variant: .primary))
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
        model.operations.request(OperationRequest(kind: "create-work-item", title: "Criar \(draft.kind)", target: scope,
                                                  account: model.account(connector), detail: "“\(title)”") {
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
            Text("Editar #\(item.number)").type(Typo.sectionTitle)
            LabeledField(label: "Título", placeholder: item.title, text: $title)
            HStack {
                Spacer()
                Button("Cancelar") { dismiss() }.buttonStyle(WSButtonStyle()).keyboardShortcut(.cancelAction)
                Button("Revisar e salvar") { submit() }.buttonStyle(WSButtonStyle(variant: .primary))
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || title == item.title)
            }
        }
        .padding(Size.space6).frame(width: 480).background(Palette.overlay)
        .onAppear { title = item.title }
    }

    private func submit() {
        guard let port = model.composition.port(connector, (any WorkItemsPort).self) else { return }
        let newTitle = title
        model.operations.request(OperationRequest(kind: "edit-\(item.id)", title: "Editar #\(item.number)", target: item.id,
                                                  account: model.account(connector), detail: "Novo título: “\(newTitle)”") {
            do { _ = try await port.change(item, .edit(title: newTitle, body: nil)); return .confirmed }
            catch CommandError.timedOut { return .unknown }
            catch { return .recoverableFailure(WorkErrorText.describe(error)) }
        })
        dismiss()
    }
}
