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
    @State private var error: String?
    @State private var loading = true
    @State private var isNarrow = false

    private var isOffline: Bool { if case .offline = model.connectors.states[connector] { true } else { false } }

    var body: some View {
        @Bindable var model = model
        let visible = board.items(kind: kind, titleOrNumber: search)
        VStack(alignment: .leading, spacing: 0) {
            AzureHeader(source: "Azure Boards", symbol: "rectangle.split.3x1", title: "Itens de trabalho", subtitle: "Itens atribuídos a mim") {}
            HStack(alignment: .bottom, spacing: Size.space3) {
                AzureSearchField(placeholder: "Título ou ID", identifier: "azure-items-search", text: $search)
                AzureSelect(label: "Tipo", options: [(String?.none, "Todos os tipos")] + board.kinds.map { (Optional($0), $0) }, selection: $kind)
                    .frame(width: 180)
            }
            .padding(.bottom, Size.space5)
            notices
            if loading && board.items.isEmpty {
                HStack { ProgressView().controlSize(.small); Text("Carregando…").type(Typo.metadata) }
            } else if !board.items.isEmpty || error == nil {
                AzureCount(count: visible.count, singular: "item", plural: "itens")
                if visible.isEmpty {
                    Text(board.items.isEmpty ? "Nenhum item atribuído a você." : "Nenhum item encontrado.")
                        .type(Typo.body).foregroundStyle(Palette.textSecondary)
                        .frame(maxWidth: .infinity).padding(Size.space6)
                }
                LazyVStack(spacing: Size.space2) {
                    ForEach(visible) { item in
                        WorkItemCard(item: item, phase: board.phase(of: item), isNarrow: isNarrow) {
                            model.openWorkItem = OpenWorkItem(item: item, states: board.states(for: item))
                        }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Itens atribuídos a mim")
            }
        }
        .onGeometryChange(for: Bool.self, of: { $0.size.width < 520 }) { isNarrow = $0 }
        .task(id: model.workRefreshToken) { await load() }
        .sheet(item: $model.openWorkItem) { AzureWorkItemDetailView(connector: connector, open: $0, isOffline: isOffline) }
    }

    @ViewBuilder private var notices: some View {
        if isOffline {
            InlineNotice(tone: .warning, title: "Offline", detail: "Mostrando o último resultado. Ações remotas ficam desabilitadas até reconectar.")
                .padding(.bottom, Size.space3)
        }
        if let error {
            InlineNotice(tone: .warning, title: "Não foi possível atualizar", detail: error) {
                Button("Tentar novamente") { Task { await load() } }.buttonStyle(WSButtonStyle(variant: .link))
            }
            .padding(.bottom, Size.space3)
        }
        if board.items.count >= WorkBoard.maximumItems {
            Text("Mostrando os \(WorkBoard.maximumItems.formatted()) itens alterados mais recentemente.")
                .type(Typo.metadata).foregroundStyle(Palette.textSecondary).padding(.bottom, Size.space3)
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            let result = try await model.loadBoard(on: connector, onlyAssigned: true)
            guard !Task.isCancelled else { return }
            board = result
            if let kind, !result.kinds.contains(kind) { self.kind = nil }
            error = nil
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
        .accessibilityHint("Abre os detalhes")
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Size.radiusCard) }
    private var badge: some View { WorkItemStateBadge(state: item.state, phase: phase) }
}
