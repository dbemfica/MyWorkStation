import SwiftUI
import Domain

/// Tarefas atribuídas à pessoa e PRs abertos por ela, em três raias.
struct DashboardBoard: View {
    let summary: DashboardSummary
    let open: (DashboardSheet) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space3) {
            Text(DashboardLabels.planTitle).type(Typo.sectionTitle).foregroundStyle(Palette.textEmphasis).accessibilityAddTraits(.isHeader)
            HStack(alignment: .top, spacing: Size.space3) {
                DashboardLane(title: UIText(.dashboardToDo), color: Palette.textSecondary, items: summary.planned, today: summary.today, open: open)
                DashboardLane(title: UIText(.dashboardInProgress), color: Palette.accent, items: summary.active, isActive: true, today: summary.today, open: open)
                DashboardLane(title: UIText(.dashboardMyOpenPullRequests), color: Palette.approval, items: summary.authored, today: summary.today, open: open)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct DashboardLane: View {
    static let limit = 8

    let title: UIText
    let color: Color
    let items: [DashboardItem]
    var isActive = false
    let today: Date
    let open: (DashboardSheet) -> Void
    @State private var showsAll = false

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space2) {
            HStack(spacing: Size.space2) {
                DashboardSwatch(color: color)
                Text(title).type(Typo.bodyEmphasis).foregroundStyle(Palette.textEmphasis).accessibilityAddTraits(.isHeader)
                Spacer(minLength: Size.space1)
                Text("\(items.count)").type(Typo.metadata).monospacedDigit().foregroundStyle(Palette.textSecondary)
            }
            .padding(.bottom, Size.space1)
            if items.isEmpty {
                Text(UIText(.dashboardNoItems)).type(Typo.metadata).foregroundStyle(Palette.textSecondary).padding(.vertical, Size.space2)
            }
            ForEach(showsAll ? items : Array(items.prefix(Self.limit))) { item in
                DashboardCard(item: item, section: .plan, isActive: isActive, today: today, open: open)
                    // A raia estica até a mais alta; os cards, não.
                    .fixedSize(horizontal: false, vertical: true)
            }
            DashboardShowAll(count: items.count, limit: Self.limit, section: title, showsAll: $showsAll)
        }
        .padding(Size.space3)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .surface(radius: Size.radiusCard, fill: Palette.rail)
    }
}

/// Seção em três colunas, com cards da mesma altura em cada linha.
struct DashboardGrid: View {
    private static let columns = 3
    private static let limit = 9

    let title: UIText
    let items: [DashboardItem]
    let section: DashboardSection
    let today: Date
    let empty: UIText
    let open: (DashboardSheet) -> Void
    @State private var showsAll = false

    var body: some View {
        let shown = showsAll ? items : Array(items.prefix(Self.limit))
        VStack(alignment: .leading, spacing: Size.space3) {
            Text(title).type(Typo.sectionTitle).foregroundStyle(Palette.textEmphasis).accessibilityAddTraits(.isHeader)
            if items.isEmpty { Text(empty).type(Typo.metadata).foregroundStyle(Palette.textSecondary) }
            VStack(spacing: Size.space2) {
                ForEach(Array(stride(from: 0, to: shown.count, by: Self.columns)), id: \.self) { start in
                    HStack(spacing: Size.space2) {
                        ForEach(0..<Self.columns, id: \.self) { column in
                            if shown.indices.contains(start + column) {
                                DashboardCard(item: shown[start + column], section: section, today: today, open: open)
                            } else {
                                Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
                            }
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            DashboardShowAll(count: items.count, limit: Self.limit, section: title, showsAll: $showsAll)
        }
    }
}

private struct DashboardShowAll: View {
    let count: Int
    let limit: Int
    let section: UIText
    @Binding var showsAll: Bool

    var body: some View {
        if count > limit {
            Button(showsAll ? UIText(.dashboardShowLess) : UIText(.dashboardShowAll(count: "\(count)"))) { showsAll.toggle() }
                .buttonStyle(WSButtonStyle(variant: .link))
                .accessibilityHint(section)
        }
    }
}

private struct DashboardCard: View {
    let item: DashboardItem
    let section: DashboardSection
    var isActive = false
    let today: Date
    let open: (DashboardSheet) -> Void

    var body: some View {
        let chips = DashboardLabels.chips(item, in: section, isActive: isActive, today: today)
        Button { open(.item(item, section, isActive: isActive)) } label: {
            VStack(alignment: .leading, spacing: Size.space2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: DashboardLabels.symbol(item.kind)).font(.system(size: 12, weight: .medium))
                        .foregroundStyle(DashboardLabels.color(item.source))
                    Text("\(item.service) · \(item.kindLabel) \(item.reference)").type(Typo.metadata).foregroundStyle(Palette.textSecondary)
                }
                Text(item.title).type(Typo.bodyEmphasis).foregroundStyle(Palette.textEmphasis).lineLimit(4)
                Text(item.project).type(Typo.metadata).foregroundStyle(Palette.textSecondary).lineLimit(2)
                WorkItemTags(tags: item.tags, limit: 3)
                if !chips.isEmpty {
                    Spacer(minLength: 0)
                    DashboardChips(chips: chips)
                }
            }
            .multilineTextAlignment(.leading)
            .padding(Size.space3)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .modifier(DashboardHover(radius: Size.radiusSurface, fill: Palette.surface))
        }
        .clickableCursor()
        .buttonStyle(PressFeedbackStyle())
        .focusRing(radius: Size.radiusSurface)
        .accessibilityLabel(item.title)
        .accessibilityValue(UIText.joined([DashboardLabels.metadata(item)] + chips.map(\.label) + [WorkItemTags.spoken(item.tags)], separator: ", "))
        .accessibilityHint(UIText(.dashboardShowsDetails))
    }
}

struct DashboardChips: View {
    let chips: [DashboardChip]

    var body: some View {
        // Numa raia estreita, os selos ficam um abaixo do outro.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Size.space1) { content }
            VStack(alignment: .leading, spacing: Size.space1) { content }
        }
    }

    private var content: some View {
        ForEach(chips, id: \.self) { chip in
            Text(chip.label).type(Typo.metadata).foregroundStyle(chip.tone.foreground)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: Size.radiusInlineCode).fill(chip.tone.surface))
                .fixedSize()
        }
    }
}
