import SwiftUI
import Domain

private struct PanelTitle: View {
    let title: String
    let symbol: String
    let period: String

    var body: some View {
        HStack(spacing: Size.space2) {
            Image(systemName: symbol).font(.system(size: Size.iconSmall)).foregroundStyle(Palette.accent).accessibilityHidden(true)
            Text(title).type(Typo.sectionTitle).foregroundStyle(Palette.textEmphasis).accessibilityAddTraits(.isHeader)
            Spacer(minLength: Size.space2)
            Text(period).type(Typo.metadata).foregroundStyle(Palette.textSecondary)
        }
    }
}

struct DashboardSwatch: View {
    let color: Color
    var body: some View { Circle().fill(color).frame(width: Size.statusDot, height: Size.statusDot).accessibilityHidden(true) }
}

/// Esta semana: total do plano, divisão por situação e os dois sinais que pedem ação.
struct DashboardWeekPanel: View {
    let summary: DashboardSummary
    let isCompact: Bool
    let showPlan: () -> Void
    let showReviews: () -> Void

    private var parts: [(label: String, count: Int, color: Color)] {
        [("A fazer", summary.planned.count, Palette.textSecondary), ("Em andamento", summary.active.count, Palette.accent),
         ("PRs abertos por mim", summary.authored.count, Palette.approval)]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space5) {
            PanelTitle(title: "Esta semana", symbol: "calendar", period: DashboardLabels.week(summary.week))
            HStack {
                VStack(alignment: .leading, spacing: Size.space1) {
                    Text(number(summary.workload)).type(hero).monospacedDigit().foregroundStyle(Palette.accent)
                    Text(summary.workload == 1 ? "item no meu plano" : "itens no meu plano").type(Typo.bodyEmphasis).foregroundStyle(Palette.textEmphasis)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: Size.space4)
                if summary.workload > 0 { ring.frame(width: isCompact ? 80 : 112, height: isCompact ? 80 : 112).accessibilityHidden(true) }
            }
            VStack(spacing: Size.space2) {
                ForEach(parts, id: \.label) { part in
                    HStack(spacing: Size.space2) {
                        DashboardSwatch(color: part.color)
                        Text(part.label).type(Typo.body)
                        Spacer(minLength: Size.space2)
                        Text(number(part.count)).type(Typo.bodyEmphasis).monospacedDigit().foregroundStyle(Palette.textEmphasis)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            HStack(spacing: Size.space2) {
                signal("Com prazo hoje", summary.dueToday, .warning, hint: DashboardLabels.planHint, action: showPlan)
                signal("Para eu revisar", summary.reviews.count, .approval, hint: "Ir para Aguardando minha revisão", action: showReviews)
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .padding(Size.space5)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(LinearGradient(stops: [.init(color: Palette.selection, location: 0), .init(color: Palette.surface, location: 0.68)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: Size.radiusCard))
        .surface(radius: Size.radiusCard, fill: .clear)
    }

    private var hero: WorkstationTokens.TypeStyle {
        isCompact ? .init(size: 52, lineHeight: 52, weight: .bold) : .init(size: 72, lineHeight: 72, weight: .bold)
    }

    private func number(_ value: Int) -> String { summary.hasPlan ? "\(value)" : "–" }

    private var ring: some View {
        let total = Double(max(1, summary.workload))
        let ends = parts.indices.map { index in Double(parts[...index].reduce(0) { $0 + $1.count }) / total }
        return ZStack {
            ForEach(parts.indices, id: \.self) { index in
                Circle().trim(from: index == 0 ? 0 : ends[index - 1], to: ends[index])
                    .stroke(parts[index].color, lineWidth: 12)
            }
        }
        .rotationEffect(.degrees(-90))
        .padding(6)
    }

    private func signal(_ title: String, _ count: Int, _ tone: Tone, hint: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: Size.space1) {
                Text(number(count)).type(Typo.sectionTitle).monospacedDigit()
                Text(title).type(Typo.label)
            }
            .foregroundStyle(tone.foreground)
            .padding(.horizontal, Size.space3).padding(.vertical, Size.space2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .surface(radius: Size.radiusControl, fill: tone.surface)
            .contentShape(Rectangle())
        }
        .clickableCursor()
        .buttonStyle(PressFeedbackStyle())
        .focusRing()
        .accessibilityLabel(title)
        .accessibilityValue(number(count))
        .accessibilityHint(hint)
    }
}

/// Semana anterior: quatro indicadores, que abrem a lista de registros, e os commits de cada dia.
struct DashboardHistoryPanel: View {
    let summary: DashboardSummary
    let name: (ConnectorID) -> String
    let open: (DashboardMetric) -> Void

    private let barArea: CGFloat = 120
    /// Deixa espaço para o número acima da maior barra.
    private let barHeight: CGFloat = 96

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space4) {
            PanelTitle(title: "Semana anterior", symbol: "clock.arrow.circlepath", period: DashboardLabels.week(summary.previousWeek))
            HStack(spacing: Size.space2) { ForEach(DashboardMetric.allCases) { metric($0) } }.fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .firstTextBaseline, spacing: Size.space3) {
                Text("Commits por dia").type(Typo.bodyEmphasis).foregroundStyle(Palette.textEmphasis).accessibilityAddTraits(.isHeader)
                Spacer(minLength: Size.space2)
                ForEach(summary.bars.first?.counts.map(\.source) ?? [], id: \.self) { source in
                    HStack(spacing: 6) {
                        DashboardSwatch(color: DashboardLabels.color(source))
                        Text(name(source)).type(Typo.metadata).foregroundStyle(Palette.textSecondary)
                    }
                }
            }
            HStack(spacing: Size.space1) { ForEach(summary.bars) { bar($0) } }
                .background(alignment: .top) { gridLines }
        }
        .padding(Size.space5)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .surface(radius: Size.radiusCard)
    }

    private func metric(_ metric: DashboardMetric) -> some View {
        let count = summary.hasHistory ? "\(metric.count(in: summary))" : "–"
        return Button { open(metric) } label: {
            VStack(alignment: .leading, spacing: 0) {
                Text(count).type(.init(size: 24, lineHeight: 30, weight: .bold)).monospacedDigit().foregroundStyle(Palette.textEmphasis)
                Text(metric.title).type(Typo.metadata).foregroundStyle(Palette.textSecondary).multilineTextAlignment(.leading)
            }
            .padding(Size.space2)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .modifier(DashboardHover(radius: Size.radiusControl, fill: Palette.neutralSurface))
        }
        .clickableCursor()
        .buttonStyle(PressFeedbackStyle())
        .disabled(!summary.hasHistory)
        .focusRing()
        .accessibilityLabel(metric.title)
        .accessibilityValue(count)
        .accessibilityHint("Mostra os registros")
    }

    private var gridLines: some View {
        VStack(spacing: 0) {
            ForEach(0..<5, id: \.self) { _ in
                Spacer(minLength: 0)
                Rectangle().fill(Palette.separator).frame(height: Size.borderWidth)
            }
        }
        .frame(height: barArea)
        .accessibilityHidden(true)
    }

    private func bar(_ bar: DashboardSummary.Bar) -> some View {
        let day = DashboardLabels.weekday(bar.day)
        let breakdown = bar.counts.map { "\(name($0.source)): \($0.count)" }.joined(separator: " · ")
        return VStack(spacing: Size.space1) {
            VStack(spacing: Size.space1) {
                Spacer(minLength: 0)
                Text(summary.hasHistory ? "\(bar.total)" : "–").type(Typo.metadata).monospacedDigit().foregroundStyle(Palette.textSecondary)
                VStack(spacing: 0) {
                    ForEach(bar.counts.reversed(), id: \.source) { part in
                        Rectangle().fill(DashboardLabels.color(part.source))
                            .frame(height: CGFloat(part.count) / CGFloat(summary.barScale) * barHeight)
                    }
                }
                .frame(minHeight: 2)
                .frame(maxWidth: 32)
                .background(Palette.componentBorder)
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
            }
            .frame(height: barArea)
            Text(day.prefix(3)).type(Typo.metadata).foregroundStyle(Palette.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .help("\(day) · \(breakdown)")
        .accessibilityElement()
        .accessibilityLabel("\(day), \(bar.total) \(bar.total == 1 ? "commit" : "commits"). \(breakdown)")
    }
}

/// Superfície clicável que clareia sob o ponteiro.
struct DashboardHover: ViewModifier {
    let radius: CGFloat
    let fill: Color
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .surface(radius: radius, fill: hovering ? Palette.hover : fill)
            .contentShape(RoundedRectangle(cornerRadius: radius))
            .onHover { hovering = $0 }
    }
}
