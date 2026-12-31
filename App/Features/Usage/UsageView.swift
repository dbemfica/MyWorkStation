import SwiftUI
import Domain
import Application

/// Área Uso (⌘U): cota e consumo de cada agente conectado, e tokens das sessões deste Mac por dia, modelo e sessão.
struct UsageView: View {
    @Environment(AppModel.self) private var model
    let padding: CGFloat
    /// Conta escolhida no filtro de consumo.
    @State var filter = UsageReport.Filter.all
    @State private var refreshing = false

    /// Muda com o fuso do sistema, que altera o agrupamento por dia.
    @State private var timeZone = TimeZone.current


    private func report(_ filter: UsageReport.Filter = .all) -> UsageReport {
        var calendar = Calendar.current
        calendar.timeZone = timeZone
        return model.sessions.usageReport(calendar: calendar, filter: filter)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Size.space6) {
                ViewHeader(title: UIText(.usageTitle), subtitle: UIText(.usageSubtitle)) {
                    Button(UIText(.panelRefresh), systemImage: "arrow.clockwise") { Task { await refresh() } }
                        .buttonStyle(WSButtonStyle(variant: .secondary))
                        .disabled(refreshing)
                }
                let all = report()
                let filters = model.usageFilters(all)
                // A opção pode sumir com a tela aberta, por exemplo quando a conta desconecta.
                let current = filters.contains { $0.filter == filter } ? filter : .all
                let report = current == .all ? all : report(current)
                agents(all)
                if !filters.isEmpty { filterPicker(filters, current: current) }
                if report.isEmpty && current != .all {
                    EmptyState(message: UIText(.usageNoneForAccount), detail: UIText(.usageNoneForAccountHint),
                               symbol: "chart.bar")
                } else if report.isEmpty {
                    EmptyState(message: UIText(.usageNone), detail: UIText(.usageNoneHint),
                               symbol: "chart.bar")
                } else {
                    totals(report)
                    section(UIText(.usageByDay)) {
                        ForEach(report.byDay.suffix(14).reversed()) { row in
                            usageRow(title: UIText.day(row.day), usage: row.usage, max: report.maxDayTokens)
                        }
                    }
                    section(UIText(.usageByModel)) {
                        ForEach(report.byModel) { row in
                            usageRow(title: modelName(row.providerID, row.modelID), usage: row.usage, max: report.maxModelTokens)
                        }
                    }
                    section(UIText(.usageBySession)) {
                        ForEach(report.bySession.prefix(25)) { row in
                            Button {
                                model.sessions.selectedSessionID = row.sessionID
                                model.connectors.navigate(to: .agents)
                            } label: {
                                usageRow(title: UIText(row.title), subtitle: model.usageLabel(row.providerID, account: row.accountID), usage: row.usage,
                                         max: report.maxSessionTokens)
                                    .contentShape(Rectangle())
                            }
                            .clickableCursor()
                            .buttonStyle(.plain)
                            .focusRing(radius: 6)
                            .accessibilityHint(UIText(.usageOpenSession))
                        }
                    }
                    Text(UIText(.usageCostNote))
                        .type(Typo.caption).foregroundStyle(Palette.textSecondary)
                }
            }
            .padding(padding)
            .frame(maxWidth: 900, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange).receive(on: RunLoop.main)) { _ in timeZone = .current }
        // Refaz a leitura quando uma conta conecta com a tela aberta.
        .task(id: model.usageRefs) { await refresh() }
    }

    private func refresh() async {
        refreshing = true
        await model.refreshUsage()
        refreshing = false
    }

    // MARK: Cota por agente

    @ViewBuilder private func agents(_ report: UsageReport) -> some View {
        if !model.usageAgents.isEmpty {
            VStack(alignment: .leading, spacing: Size.space3) {
                section(UIText(.usageByAgent)) {
                    ForEach(model.usageAgents) { descriptor in
                        agentUsage(descriptor, report: report)
                    }
                }
                Text(UIText(.usageServicesNote))
                    .type(Typo.caption).foregroundStyle(Palette.textSecondary)
            }
        }
    }

    private func filterPicker(_ options: [UsageFilterOption], current: UsageReport.Filter) -> some View {
        HStack(spacing: Size.space2) {
            Text(UIText(.usageInThisApp)).type(Typo.bodyEmphasis)
            Spacer()
            Picker(UIText(.commonAccount), selection: Binding(get: { current }, set: { filter = $0 })) {
                ForEach(options) { Text($0.label).tag($0.filter) }
            }
            .clickableCursor()
            .pickerStyle(.menu)
            .fixedSize()
            .accessibilityHint(UIText(.usageFilterHint))
        }
    }

    private func agentUsage(_ descriptor: ConnectorDescriptor, report: UsageReport) -> some View {
        let name = model.agentShortName(descriptor.id)
        let accounts = model.usageAccounts(of: descriptor.id)
        return VStack(alignment: .leading, spacing: Size.space3) {
            // Com uma conta só, o nome do agente fica na própria linha dela.
            if accounts.count > 1 { Text(name).type(Typo.bodyEmphasis) }
            ForEach(accounts, id: \.ref) { account in
                if accounts.count > 1 && account.ref != accounts.first?.ref { Divider() }
                accountUsage(account.ref, title: accounts.count > 1 ? UIText(model.accounts.nameText(of: account.ref)) : .verbatim(name),
                             label: accounts.count > 1 ? UIText { [account = model.accounts.nameText(of: account.ref)] text in .usageAccountOf(agent: name, account: text(account)) } : .verbatim(name), report: report)
            }
            if let old = model.unidentifiedUsageNote(descriptor.id, report: report) { note(old) }
        }
        .padding(Size.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func accountUsage(_ ref: AgentAccountRef, title: UIText, label: UIText, report: UsageReport) -> some View {
        let usage = model.sessions.usage(of: ref)
        let connection = model.usageConnectionNote(ref)
        return VStack(alignment: .leading, spacing: Size.space2) {
            HStack {
                Text(title).type(Typo.bodyEmphasis)
                Spacer()
                if usage.isLoading {
                    Text(UIText(.usageUpdating)).type(Typo.caption).foregroundStyle(Palette.textSecondary)
                } else if let date = usage.windowsReadAt {
                    Text(UIText { text in .usageReadAt(date: text(.relative(date))) }).type(Typo.caption).foregroundStyle(Palette.textSecondary)
                }
            }
            ForEach(usage.windows ?? []) { window in
                quotaRow(window, agent: label)
            }
            if let connection {
                note(connection)
            } else {
                if let notice = model.sessions.quotaNotice(ref) { note(UIText(notice)) }
                if let totals = model.accountTokensNote(ref) { note(totals) }
                if let notice = model.sessions.tokensNotice(ref) { note(UIText(notice)) }
            }
            note(model.localUsageNote(ref, report: report))
        }
    }

    private func note(_ text: UIText) -> some View {
        Text(text).type(Typo.caption).foregroundStyle(Palette.textSecondary)
    }

    private func quotaRow(_ window: UsageLimitWindow, agent: UIText) -> some View {
        let percent = Int((window.usedFraction * 100).rounded())
        let detail = window.detail.map { UIText($0) }
        let resets = window.resetsAt.map { date in UIText { text in .usageRenews(when: text(.relative(date))) } }
        return HStack(spacing: Size.space3) {
            Text(window.label).type(Typo.metadata).foregroundStyle(Palette.textSecondary).frame(width: 130, alignment: .leading)
            ProgressView(value: window.usedFraction)
                .tint(window.usedFraction > 0.85 ? Palette.warning : Palette.accent)
            Text("\(percent)%").type(Typo.metadata).monospacedDigit().frame(width: 44, alignment: .trailing)
            Text(UIText.joined([detail, resets])).type(Typo.caption).foregroundStyle(Palette.textSecondary)
                .frame(width: 210, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(UIText { [agent, label = window.label] text in .usageWindowOf(agent: text(agent), label: text(label)) })
        .accessibilityValue(UIText.joined([UIText(.usagePercentUsed(percent: "\(percent)")), detail, resets], separator: ", "))
    }

    // MARK: Totais

    private func totals(_ report: UsageReport) -> some View {
        let t = report.total
        return HStack(spacing: Size.space3) {
            tile(UIText(.usageTokens), .tokens(t.totalTokens))
            tile(UIText(.usageInput), .tokens(t.totalInputTokens))
            tile(UIText(.usageOutput), .tokens(t.outputTokens))
            tile(UIText(.usageCache), .verbatim(t.cacheHitRate.map { "\(Int(($0 * 100).rounded()))%" } ?? "—"), detail: UIText(.usageOfInput))
            tile(UIText(.usageEstimatedCost), t.costUSD.map(UIText.cost) ?? .verbatim("—"), detail: report.costIsPartial ? UIText(.usagePartial) : nil)
        }
    }

    private func tile(_ title: UIText, _ value: UIText, detail: UIText? = nil) -> some View {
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

    private func section<Content: View>(_ title: UIText, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Size.space3) {
            SectionTitle(text: title)
            GroupedList { content() }
        }
    }

    private func usageRow(title: UIText, subtitle: UIText? = nil, usage: TokenUsage, max: Int) -> some View {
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
            Text(UIText.tokens(usage.totalTokens)).type(Typo.metadata).monospacedDigit().frame(width: 80, alignment: .trailing)
            Text(usage.costUSD.map(UIText.cost) ?? .verbatim("")).type(Typo.caption).foregroundStyle(Palette.textSecondary).monospacedDigit()
                .frame(width: 80, alignment: .trailing)
        }
        .padding(.horizontal, Size.space3)
        .frame(minHeight: 40)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(UIText.joined([title, subtitle], separator: ", "))
        .accessibilityValue(UIText.joined([
            UIText { text in .usageTokenCount(tokens: text(.tokens(usage.totalTokens))) },
            usage.costUSD.map { cost in UIText { text in .usageCostEstimated(cost: text(.cost(cost))) } },
        ], separator: ", "))
    }

    private func modelName(_ provider: ConnectorID, _ id: String) -> UIText {
        let name = model.sessions.catalog.first { $0.providerID == provider && $0.id == id }?.displayName ?? id
        return .joined([.verbatim("\(model.agentShortName(provider))"), KnownName.model(name)])
    }
}
