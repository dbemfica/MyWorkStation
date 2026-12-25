import SwiftUI
import Domain
import Application

/// Área Uso (⌘U): cota e consumo de cada agente conectado, e tokens das sessões deste Mac por dia, modelo e sessão.
struct UsageView: View {
    @Environment(AppModel.self) private var model
    let padding: CGFloat
    @State private var refreshing = false

    /// Muda com o fuso do sistema, que altera o agrupamento por dia.
    @State private var timeZone = TimeZone.current

    private var report: UsageReport {
        var calendar = Calendar.current
        calendar.timeZone = timeZone
        return model.sessions.usageReport(calendar: calendar)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Size.space6) {
                ViewHeader(title: "Uso", subtitle: "Cota e consumo de cada agente conectado, e tokens, cache e custo estimado das sessões neste Mac.") {
                    Button("Atualizar", systemImage: "arrow.clockwise") { Task { await refresh() } }
                        .buttonStyle(WSButtonStyle(variant: .secondary))
                        .disabled(refreshing)
                }
                let report = report
                agents(report)
                if report.isEmpty {
                    EmptyState(message: "Ainda não há uso registrado.", detail: "O uso aparece depois do primeiro turno de uma sessão com um agente que informa tokens.",
                               symbol: "chart.bar")
                } else {
                    totals(report)
                    section("Por dia") {
                        ForEach(report.byDay.suffix(14).reversed()) { row in
                            usageRow(title: row.day.formatted(date: .abbreviated, time: .omitted), usage: row.usage, max: report.maxDayTokens)
                        }
                    }
                    section("Por modelo") {
                        ForEach(report.byModel) { row in
                            usageRow(title: modelName(row.providerID, row.modelID), usage: row.usage, max: report.maxModelTokens)
                        }
                    }
                    section("Por sessão") {
                        ForEach(report.bySession.prefix(25)) { row in
                            Button {
                                model.sessions.selectedSessionID = row.id
                                model.connectors.navigate(to: .agents)
                            } label: {
                                usageRow(title: row.title, subtitle: model.agentShortName(row.providerID), usage: row.usage,
                                         max: report.maxSessionTokens)
                                    .contentShape(Rectangle())
                            }
                            .clickableCursor()
                            .buttonStyle(.plain)
                            .focusRing(radius: 6)
                            .accessibilityHint("Abrir a sessão")
                        }
                    }
                    Text("Custo estimado pelo próprio agente (Claude Code e OpenCode informam; os demais não). Não é uma fatura: na assinatura, o consumo vale pela cota acima.")
                        .type(Typo.caption).foregroundStyle(Palette.textSecondary)
                }
            }
            .padding(padding)
            .frame(maxWidth: 900, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange).receive(on: RunLoop.main)) { _ in timeZone = .current }
        // Refaz a leitura quando um agente conecta com a tela aberta.
        .task(id: model.usageAgents.map(\.id)) { await refresh() }
    }

    private func refresh() async {
        refreshing = true
        await model.sessions.refreshUsageLimits(providers: model.usageAgents.map(\.id))
        refreshing = false
    }

    // MARK: Cota por agente

    @ViewBuilder private func agents(_ report: UsageReport) -> some View {
        if !model.usageAgents.isEmpty {
            VStack(alignment: .leading, spacing: Size.space3) {
                section("Cota e consumo por agente") {
                    ForEach(model.usageAgents) { descriptor in
                        agentUsage(descriptor, app: report.usage(of: descriptor.id))
                    }
                }
                Text("GitHub e Azure DevOps não consomem tokens: a IA do GitHub é o GitHub Copilot, e a do Google é o Antigravity.")
                    .type(Typo.caption).foregroundStyle(Palette.textSecondary)
            }
        }
    }

    private func agentUsage(_ descriptor: ConnectorDescriptor, app: TokenUsage) -> some View {
        let name = model.agentShortName(descriptor.id)
        let entry = model.sessions.usageLimits[descriptor.id]
        return VStack(alignment: .leading, spacing: Size.space2) {
            HStack {
                Text(name).type(Typo.bodyEmphasis)
                Spacer()
                if let entry {
                    Text("Lido \(entry.updatedAt.formatted(.relative(presentation: .named)))").type(Typo.caption).foregroundStyle(Palette.textSecondary)
                }
            }
            ForEach(entry?.windows ?? []) { window in
                quotaRow(window, agent: name)
            }
            if let notice = model.sessions.quotaNotice(descriptor.id) { note(notice) }
            if let totals = model.sessions.accountTokens[descriptor.id] {
                note("Na conta: " + totals.map { "\($0.label.lowercased()) \(TokenFormat.short($0.tokens))" }.joined(separator: " · ") + " tokens")
            }
            if let notice = model.sessions.tokensNotice(descriptor.id) { note(notice) }
            note(model.sessions.runtimeCapabilities(descriptor.id).tokenUsage
                ? "Neste app: \(TokenFormat.short(app.totalTokens)) tokens"
                : "Os tokens usados neste app ainda não são contados para este agente.")
        }
        .padding(Size.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func note(_ text: String) -> some View {
        Text(text).type(Typo.caption).foregroundStyle(Palette.textSecondary)
    }

    private func quotaRow(_ window: UsageLimitWindow, agent: String) -> some View {
        let percent = Int((window.usedFraction * 100).rounded())
        let resets = window.resetsAt.map { "renova \($0.formatted(.relative(presentation: .named)))" }
        return HStack(spacing: Size.space3) {
            Text(window.label).type(Typo.metadata).foregroundStyle(Palette.textSecondary).frame(width: 130, alignment: .leading)
            ProgressView(value: window.usedFraction)
                .tint(window.usedFraction > 0.85 ? Palette.warning : Palette.accent)
            Text("\(percent)%").type(Typo.metadata).monospacedDigit().frame(width: 44, alignment: .trailing)
            Text([window.detail, resets].compactMap { $0 }.joined(separator: " · ")).type(Typo.caption).foregroundStyle(Palette.textSecondary)
                .frame(width: 210, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(agent), janela de \(window.label)")
        .accessibilityValue(["\(percent) por cento usado", window.detail, resets].compactMap { $0 }.joined(separator: ", "))
    }

    // MARK: Totais

    private func totals(_ report: UsageReport) -> some View {
        let t = report.total
        return HStack(spacing: Size.space3) {
            tile("Tokens", TokenFormat.short(t.totalTokens))
            tile("Entrada", TokenFormat.short(t.totalInputTokens))
            tile("Saída", TokenFormat.short(t.outputTokens))
            tile("Cache", t.cacheHitRate.map { "\(Int(($0 * 100).rounded()))%" } ?? "—", detail: "da entrada")
            tile("Custo estimado", t.costUSD.map(TokenFormat.cost) ?? "—", detail: report.costIsPartial ? "parcial" : nil)
        }
    }

    private func tile(_ title: String, _ value: String, detail: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: Size.space1) {
            Text(title).type(Typo.metadata).foregroundStyle(Palette.textSecondary)
            Text(value).type(Typo.windowTitle).foregroundStyle(Palette.text).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            if let detail { Text(detail).type(Typo.caption).foregroundStyle(Palette.textSecondary) }
        }
        .padding(Size.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface()
        .accessibilityElement(children: .combine)
    }

    // MARK: Linhas

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Size.space3) {
            SectionTitle(text: title)
            GroupedList { content() }
        }
    }

    private func usageRow(title: String, subtitle: String? = nil, usage: TokenUsage, max: Int) -> some View {
        HStack(spacing: Size.space3) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).type(Typo.body).foregroundStyle(Palette.text).lineLimit(1)
                if let subtitle { Text(subtitle).type(Typo.caption).foregroundStyle(Palette.textSecondary) }
            }
            .frame(minWidth: 160, alignment: .leading)
            GeometryReader { geo in
                RoundedRectangle(cornerRadius: 3).fill(Palette.accent.opacity(0.7))
                    .frame(width: max > 0 ? geo.size.width * CGFloat(usage.totalTokens) / CGFloat(max) : 0, height: 6)
                    .frame(maxHeight: .infinity, alignment: .center)
            }
            .frame(height: 16)
            .accessibilityHidden(true)
            Text(TokenFormat.short(usage.totalTokens)).type(Typo.metadata).monospacedDigit().frame(width: 80, alignment: .trailing)
            Text(usage.costUSD.map(TokenFormat.cost) ?? "").type(Typo.caption).foregroundStyle(Palette.textSecondary).monospacedDigit()
                .frame(width: 80, alignment: .trailing)
        }
        .padding(.horizontal, Size.space3)
        .frame(minHeight: 40)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(subtitle.map { "\(title), \($0)" } ?? title)
        .accessibilityValue("\(TokenFormat.short(usage.totalTokens)) tokens" + (usage.costUSD.map { ", \(TokenFormat.cost($0)) estimados" } ?? ""))
    }

    private func modelName(_ provider: ConnectorID, _ id: String) -> String {
        let name = model.sessions.catalog.first { $0.providerID == provider && $0.id == id }?.displayName ?? id
        return "\(model.agentShortName(provider)) · \(name)"
    }
}
