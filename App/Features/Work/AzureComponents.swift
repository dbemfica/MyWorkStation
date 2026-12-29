import SwiftUI
import Domain

/// Cabeçalho das áreas do Azure: selo e nome da origem, título, subtítulo e ações.
struct AzureHeader<Actions: View>: View {
    let source: String
    let symbol: String
    let title: String
    let subtitle: String
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space1) {
            HStack(spacing: Size.space2) {
                Image(systemName: symbol).font(.system(size: Size.iconSmall - 2))
                    .foregroundStyle(Palette.approval)
                    .frame(width: 28, height: 28)
                    .background(RoundedRectangle(cornerRadius: Size.radiusControl).fill(Palette.approvalSurface))
                    .accessibilityHidden(true)
                Text(source).type(Typo.body).foregroundStyle(Palette.textSecondary)
            }
            .padding(.bottom, Size.space2)
            // Sem espaço para título e ações lado a lado, as ações descem.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Size.space3) {
                    titles.fixedSize()
                    Spacer(minLength: Size.space3)
                    HStack(spacing: Size.space2) { actions }.fixedSize()
                }
                VStack(alignment: .leading, spacing: Size.space3) {
                    titles
                    HStack(spacing: Size.space2) { actions }
                }
            }
        }
        .padding(.top, Size.space4)
        .padding(.bottom, Size.space8)
    }

    private var titles: some View {
        VStack(alignment: .leading, spacing: Size.space1) {
            Text(title).type(Typo.windowTitle).foregroundStyle(Palette.textEmphasis).accessibilityAddTraits(.isHeader)
            Text(subtitle).type(Typo.body).foregroundStyle(Palette.textSecondary)
        }
    }
}

/// Rótulo persistente acima de um filtro.
private struct FilterLabel<Field: View>: View {
    let label: String
    @ViewBuilder var field: Field
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).type(Typo.label).foregroundStyle(Palette.text).accessibilityHidden(true)
            field
        }
    }
}

private extension View {
    func azureField() -> some View {
        padding(.horizontal, Size.space3)
            .frame(minHeight: Size.controlHeight)
            .background(RoundedRectangle(cornerRadius: Size.radiusControl).fill(Palette.surface))
            .overlay(RoundedRectangle(cornerRadius: Size.radiusControl).strokeBorder(Palette.border, lineWidth: Size.borderWidth))
    }
}

struct AzureSearchField: View {
    let placeholder: String
    let identifier: String
    @Binding var text: String
    @FocusState private var focused: Bool

    var body: some View {
        FilterLabel(label: "Buscar") {
            TextField("Buscar", text: $text, prompt: Text(placeholder).foregroundStyle(Palette.textSecondary))
                .textFieldStyle(.plain).type(Typo.body).foregroundStyle(Palette.text)
                .focused($focused)
                .azureField()
                .contentShape(Rectangle())
                .onTapGesture { focused = true }
                .focusRing()
                .accessibilityLabel("Buscar")
                .accessibilityIdentifier(identifier)
        }
        .frame(minWidth: 180, maxWidth: .infinity)
    }
}

/// Seletor com a aparência dos campos do Azure. O menu é o do sistema.
struct AzureSelect<Value: Hashable>: View {
    let label: String
    var showsLabel = true
    let options: [(Value, String)]
    @Binding var selection: Value

    private var current: String { options.first { $0.0 == selection }?.1 ?? "" }

    var body: some View {
        if showsLabel { FilterLabel(label: label) { menu } } else { menu }
    }

    private var menu: some View {
        Menu {
            Picker(label, selection: $selection) { ForEach(options, id: \.0) { Text($0.1).tag($0.0) } }
                .pickerStyle(.inline).labelsHidden()
        } label: {
            HStack(spacing: Size.space2) {
                Text(current).type(Typo.body).foregroundStyle(Palette.text).lineLimit(1)
                Spacer(minLength: Size.space1)
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.textSecondary)
            }
            .azureField()
            .contentShape(Rectangle())
        }
        .clickableCursor()
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .focusRing()
        .accessibilityLabel(label)
        .accessibilityValue(current)
    }
}

/// Contagem acima da lista.
struct AzureCount: View {
    let count: Int
    let singular: String
    let plural: String
    var body: some View {
        Text("\(count) \(count == 1 ? singular : plural)").type(Typo.metadata).foregroundStyle(Palette.textSecondary)
            .accessibilityAddTraits(.updatesFrequently)
            .padding(.bottom, Size.space2)
    }
}

/// Tipo com ponto colorido e ID. O nome do tipo sempre acompanha a cor.
struct WorkItemKindLabel: View {
    let item: WorkItem

    static func color(_ kind: String) -> Color {
        switch kind {
        case "Task": Palette.workItemTask
        case "Bug": Palette.workItemBug
        case "User Story", "Product Backlog Item", "Requirement": Palette.workItemStory
        case "Feature": Palette.workItemFeature
        case "Epic": Palette.workItemEpic
        default: Palette.textSecondary
        }
    }

    var body: some View {
        HStack(spacing: Size.space2) {
            HStack(spacing: 6) {
                Circle().fill(Self.color(item.kind)).frame(width: Size.statusDot, height: Size.statusDot).accessibilityHidden(true)
                Text(item.kind)
            }
            Text(verbatim: "#\(item.number)").monospacedDigit()
        }
        .type(Typo.metadata).foregroundStyle(Palette.textSecondary).lineLimit(1)
    }
}

struct WorkItemStateBadge: View {
    let state: String
    let phase: WorkItemPhase?

    private var tone: Tone {
        switch phase {
        case .inProgress, .resolved: .approval
        case .completed: .good
        case .proposed, .removed, nil: .neutral
        }
    }

    var body: some View {
        Text(state).type(Typo.metadata)
            .foregroundStyle(tone == .neutral ? Palette.text : tone.foreground)
            .lineLimit(1)
            .padding(.horizontal, Size.space2).padding(.vertical, 2)
            .background(Capsule().fill(tone.surface))
            .fixedSize()
    }
}

/// Tags do card em selos neutros, com contorno para não se confundirem com estado e prazo.
struct WorkItemTags: View {
    let tags: [String]
    /// Quantas mostrar antes do `+N`; nulo mostra todas.
    var limit: Int?

    /// Texto para o VoiceOver, sempre com todas as tags.
    static func spoken(_ tags: [String]) -> String { tags.isEmpty ? "" : "Tags: \(tags.joined(separator: ", "))" }

    var body: some View {
        if !tags.isEmpty {
            let list = TagList(tags, limit: limit)
            FlowLayout(spacing: Size.space1) {
                ForEach(list.shown, id: \.self) { chip($0).help($0) }
                if !list.hidden.isEmpty { chip("+\(list.hidden.count)").help(list.hidden.joined(separator: ", ")) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Self.spoken(tags))
        }
    }

    private func chip(_ text: String) -> some View {
        Text(text).type(Typo.metadata).foregroundStyle(Palette.textSecondary).lineLimit(1).truncationMode(.tail)
            .padding(.horizontal, Size.space2).padding(.vertical, 1)
            .overlay(Capsule().strokeBorder(Palette.componentBorder, lineWidth: Size.borderWidth))
    }
}
