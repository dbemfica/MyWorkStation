import AppKit
import SwiftUI
import Domain
import Application

/// Folha aberta a partir de um card ou indicador.
enum DashboardSheet: Identifiable, Hashable {
    case item(DashboardItem, DashboardSection, isActive: Bool)
    case metric(DashboardMetric)
    var id: Self { self }
}

/// Resumo do trabalho da pessoa em todas as origens (`dashboard.html`). Mostra o que está guardado; quem decide
/// quando consultar os serviços é o `DashboardController`.
struct DashboardView: View {
    @Environment(AppModel.self) private var model
    let padding: CGFloat
    let isCompact: Bool
    @State private var sheet: DashboardSheet?

    private enum Anchor { case plan, reviews }

    var body: some View {
        let _ = BodyCounter.hit("DashboardView")
        let summary = model.dashboard.summary
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header(summary)
                    DashboardNotices()
                    if summary.sources.isEmpty {
                        placeholder
                    } else {
                        overview(summary, scroll: scroll)
                        DashboardBoard(summary: summary, open: { sheet = $0 }).padding(.top, Size.space6).id(Anchor.plan)
                        DashboardGrid(title: "Aguardando minha revisão", items: summary.reviews, section: .reviews, today: summary.today,
                                      empty: "Nenhuma revisão pendente.", open: { sheet = $0 })
                            .padding(.top, Size.space6).id(Anchor.reviews)
                        DashboardGrid(title: "Entregas da semana anterior", items: summary.delivered, section: .delivered, today: summary.today,
                                      empty: summary.hasHistory ? "Nenhuma entrega na semana anterior." : "Ainda sem dados da semana anterior.",
                                      open: { sheet = $0 })
                            .padding(.top, Size.space6)
                    }
                }
                .padding(padding)
                .frame(maxWidth: Size.dashboardMaxWidth)
                .frame(maxWidth: .infinity)
            }
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .item(let item, let section, let isActive): DashboardItemSheet(item: item, section: section, isActive: isActive, today: summary.today)
            case .metric(let metric): DashboardMetricSheet(metric: metric, week: summary.previousWeek, records: metric.records(in: summary))
            }
        }
        .modifier(DashboardRefresh())
    }

    private func header(_ summary: DashboardSummary) -> some View {
        @Bindable var dashboard = model.dashboard
        return VStack(alignment: .leading, spacing: 0) {
            ViewHeader(title: "Meu trabalho", subtitle: "Organize suas entregas e acompanhe o que precisa da sua revisão.") {
                DashboardAge()
                Button(dashboard.isRefreshing ? "Atualizando…" : "Atualizar", systemImage: "arrow.clockwise") {
                    Task { await dashboard.refresh(force: true) }
                }
                .buttonStyle(WSButtonStyle())
                .disabled(dashboard.isRefreshing || model.dashboardSources.isEmpty)
                .help("Consultar os serviços agora")
            }
            // Com uma origem só, não há o que filtrar.
            if summary.sources.count > 1 {
                SegmentedFilters(options: [(nil, "Todas as origens")] + summary.sources.map { ($0, model.displayName($0)) }, selection: $dashboard.filter)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Filtrar por origem")
                    .padding(.bottom, Size.space2)
            }
        }
    }

    @ViewBuilder private func overview(_ summary: DashboardSummary, scroll: ScrollViewProxy) -> some View {
        let current = DashboardWeekPanel(summary: summary, isCompact: isCompact,
                                         showPlan: { scroll.scrollTo(Anchor.plan, anchor: .top) },
                                         showReviews: { scroll.scrollTo(Anchor.reviews, anchor: .top) })
        let previous = DashboardHistoryPanel(summary: summary, name: model.displayName, open: { sheet = .metric($0) })
        if isCompact {
            VStack(spacing: Size.space4) { current; previous }
        } else {
            HStack(alignment: .top, spacing: Size.space4) { current; previous }.fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var placeholder: some View {
        if model.dashboardSources.isEmpty {
            VStack(alignment: .leading, spacing: Size.space2) {
                EmptyState(message: "Nenhuma origem conectada.", detail: "Conecte o GitHub ou o Azure DevOps para ver suas entregas e revisões.",
                           symbol: "square.grid.2x2")
                Button("Abrir Configurações") { model.openConnectorSettings() }.buttonStyle(WSButtonStyle(variant: .primary))
            }
        } else if model.dashboard.errors.isEmpty {
            HStack(spacing: Size.space2) {
                ProgressView().controlSize(.small)
                Text("Carregando seu trabalho…").type(Typo.body).foregroundStyle(Palette.textSecondary)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

/// Consulta o que venceu ao abrir a tela ou conectar uma origem e, com a janela à vista, confere os prazos a cada minuto.
/// Fica fora da tela para que uma mudança nas sessões não a refaça.
private struct DashboardRefresh: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content
            .task(id: model.dashboardSources) {
                await model.dashboard.refresh()
                await model.dashboard.keepFresh { NSApplication.shared.occlusionState.contains(.visible) }
            }
            .onChange(of: model.dashboardIssues) { model.dashboard.update() }
    }
}

/// Idade dos dados. Só este texto é refeito a cada minuto.
private struct DashboardAge: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let date = model.dashboard.lastRead {
            TimelineView(.periodic(from: date, by: 60)) { context in
                Text(DashboardLabels.updated(date, now: max(context.date, Date()))).type(Typo.metadata).foregroundStyle(Palette.textSecondary)
            }
        }
    }
}

private struct DashboardNotices: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let dashboard = model.dashboard
        let failed = dashboard.errors.keys.sorted { $0.rawValue < $1.rawValue }
        let disconnected = model.disconnectedDashboardSources
        if !failed.isEmpty || !disconnected.isEmpty || dashboard.summary.isTruncated {
            VStack(spacing: Size.space2) {
                ForEach(failed, id: \.self) { id in
                    InlineNotice(tone: .warning, title: "Não foi possível atualizar \(model.displayName(id))",
                                 detail: [dashboard.errors[id], dashboard.summary.sources.contains(id) ? "Os últimos dados lidos continuam na tela." : nil]
                                    .compactMap(\.self).joined(separator: " "))
                }
                ForEach(disconnected, id: \.self) { id in
                    InlineNotice(tone: .warning, title: "\(model.displayName(id)) sem conexão", detail: "Mostrando os últimos dados lidos.") {
                        Button("Abrir Configurações") { model.openConnectorSettings() }.buttonStyle(WSButtonStyle(variant: .link))
                    }
                }
                if dashboard.summary.isTruncated {
                    InlineNotice(tone: .neutral, title: "Alguns itens ficaram de fora",
                                 detail: "Há mais registros do que o Dashboard lê por vez, ou uma organização sem acesso. As contagens podem ser menores que as reais.")
                }
            }
            .padding(.bottom, Size.space4)
        }
    }
}
