import SwiftUI
import Domain

/// Detalhes de um card, só para leitura. Mudar o item continua nas telas de cada serviço.
struct DashboardItemSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let item: DashboardItem
    let section: DashboardSection
    let isActive: Bool
    let today: Date

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space3) {
            Text(DashboardLabels.metadata(item)).type(Typo.metadata).foregroundStyle(Palette.textSecondary)
            Text(item.title).type(Typo.sectionTitle).foregroundStyle(Palette.textEmphasis)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled).accessibilityAddTraits(.isHeader)
            let chips = DashboardLabels.chips(item, in: section, isActive: isActive, today: today)
            if !chips.isEmpty { DashboardChips(chips: chips) }
            WorkItemTags(tags: item.tags)
            Text(item.summary ?? "Sem descrição.").type(Typo.body)
                .foregroundStyle(item.summary == nil ? Palette.textSecondary : Palette.text)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            HStack(spacing: Size.space2) {
                Spacer(minLength: 0)
                if let url = item.url {
                    Button("Abrir no navegador", systemImage: "arrow.up.right") { openURL(url) }.buttonStyle(WSButtonStyle())
                }
                Button("Fechar") { dismiss() }.buttonStyle(WSButtonStyle(variant: .primary)).keyboardShortcut(.cancelAction)
            }
            .padding(.top, Size.space2)
        }
        .padding(Size.space5)
        .frame(width: 480, alignment: .leading)
        .background(Palette.overlay)
        .foregroundStyle(Palette.text)
    }
}

/// Registros que formam um indicador da semana anterior.
struct DashboardMetricSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let metric: DashboardMetric
    let week: DashboardWeek
    let records: [DashboardRecord]

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space2) {
            HStack(alignment: .top, spacing: Size.space3) {
                VStack(alignment: .leading, spacing: Size.space1) {
                    Text("Semana anterior · \(DashboardLabels.week(week))").type(Typo.metadata).foregroundStyle(Palette.textSecondary)
                    Text(metric.title).type(Typo.sectionTitle).foregroundStyle(Palette.textEmphasis).accessibilityAddTraits(.isHeader)
                }
                Spacer(minLength: 0)
                Button("Fechar") { dismiss() }.buttonStyle(WSButtonStyle(variant: .primary)).keyboardShortcut(.cancelAction)
            }
            Text(records.count == 1 ? "1 registro" : "\(records.count) registros").type(Typo.metadata).foregroundStyle(Palette.textSecondary)
            if records.isEmpty {
                Text("Nenhum registro na semana anterior.").type(Typo.metadata).foregroundStyle(Palette.textSecondary).padding(.vertical, Size.space2)
            } else {
                ScrollView {
                    // Podem ser centenas de commits.
                    LazyVStack(alignment: .leading, spacing: 0) {
                        // O mesmo commit pode aparecer em dois repositórios, então a posição identifica a linha.
                        ForEach(records.indices, id: \.self) { row(records[$0]) }
                    }
                }
                .frame(height: min(448, CGFloat(records.count) * 85))
            }
        }
        .padding(Size.space5)
        .frame(width: Size.workItemDetailWidth, alignment: .leading)
        .background(Palette.overlay)
        .foregroundStyle(Palette.text)
    }

    private func row(_ record: DashboardRecord) -> some View {
        HStack(spacing: Size.space2) {
            VStack(alignment: .leading, spacing: Size.space1) {
                Text(record.title).type(Typo.bodyEmphasis).foregroundStyle(Palette.textEmphasis).lineLimit(2)
                Text(record.metadata).type(Typo.metadata).foregroundStyle(Palette.textSecondary)
                if let date = record.date { Text(DashboardLabels.day(date)).type(Typo.metadata).foregroundStyle(Palette.textSecondary) }
            }
            Spacer(minLength: 0)
            if let url = record.url { IconButton(symbol: "arrow.up.right", label: "Abrir no navegador", iconSize: 12) { openURL(url) } }
        }
        .padding(.vertical, Size.space3)
        .overlay(alignment: .top) { Rectangle().fill(Palette.separator).frame(height: Size.borderWidth) }
    }
}
