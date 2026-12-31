import SwiftUI
import Domain
import Application

/// Configurações → Conectores: genérico, guiado pelo contrato de cada conector.
struct ConnectorsSettingsSection: View {
    @Environment(AppModel.self) private var model
    let padding: CGFloat

    var body: some View {
        let visible = model.visibleConnectors
        SettingsPage(title: UIText(.settingsConnectors),
                     subtitle: UIText(.settingsOptionalAgentsAndServicesCredentialsStay), padding: padding) {
            group(UIText(.settingsAgents), visible.filter { $0.kind == .agent && !$0.isSimulated })
            group(UIText(.settingsServices), visible.filter { $0.kind == .service && !$0.isSimulated })
            group(UIText(.settingsSimulatedDevelopment), visible.filter(\.isSimulated),
                  note: UIText(.settingsFictionalDataToTestTheApp))
        }
    }

    @ViewBuilder private func group(_ title: UIText, _ connectors: [ConnectorDescriptor], note: UIText? = nil) -> some View {
        if !connectors.isEmpty {
            SettingsGroup(title: title, note: note) {
                ForEach(connectors) { ConnectorRow(descriptor: $0) }
            }
        }
    }
}

/// Linha do conector: estado e ação principal. O restante aparece ao expandir.
struct ConnectorRow: View {
    @Environment(AppModel.self) private var model
    let descriptor: ConnectorDescriptor
    @State private var fieldValues: [String: String] = [:]
    @State private var savedSecrets: Set<String> = []
    @State private var isExpanded = false

    private var state: ConnectionState { model.connectors.states[descriptor.id] ?? .checking }
    private var busy: Bool { model.connectors.busy.contains(descriptor.id) }
    private var fields: [ConnectorConfigurationField] { model.composition.configurable(descriptor.id)?.configurationFields ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: Size.space2) {
                // Sem largura para tudo numa linha, o estado desce para baixo do nome.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Size.space3) {
                        mark
                        name.fixedSize()
                        Spacer(minLength: Size.space2)
                        status
                        controls
                    }
                    HStack(spacing: Size.space3) {
                        mark
                        VStack(alignment: .leading, spacing: Size.space1) { name; status }
                        Spacer(minLength: 0)
                        controls
                    }
                }
                if state.showsGuidanceInRow, !hasSeveral { guidance }
                if !hasSeveral { IdentityChangeNotice(ref: AgentAccountRef(descriptor.id, .main)) }
            }
            .padding(.leading, Size.space4)
            .padding(.trailing, Size.space2)
            .padding(.vertical, Size.space3)

            if isExpanded {
                Divider().overlay(Palette.separator)
                expanded
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(descriptor.displayName)
    }

    private var hasSeveral: Bool { model.accounts.hasSeveral(descriptor.id) }

    // MARK: Linha

    private var mark: some View {
        Group {
            if let asset = ModelProviderIcon.asset(for: descriptor.id) {
                ModelProviderIcon(asset: asset)
            } else if let brand = descriptor.navigation.contributions.first?.brandMark {
                Image(appAsset: brand).renderingMode(.template).resizable().scaledToFit().frame(width: Size.iconSmall, height: Size.iconSmall)
            } else {
                Image(systemName: descriptor.kind == .agent ? "terminal" : descriptor.navigation.contributions.first?.symbol ?? "powerplug")
                    .font(.system(size: Size.iconSmall - 2))
            }
        }
        .foregroundStyle(Palette.text)
        .frame(width: Size.controlMinHeight, height: Size.controlMinHeight)
        .background(RoundedRectangle(cornerRadius: Size.radiusControl).fill(Palette.neutralSurface))
        .accessibilityHidden(true)
    }

    private var name: some View {
        HStack(spacing: Size.space2) {
            Text(descriptor.displayName).type(Typo.bodyEmphasis).foregroundStyle(Palette.text)
            if descriptor.isSimulated { Pill(text: UIText(.settingsSimulated), symbol: "testtube.2", tone: .warning) }
        }
    }

    private var status: some View {
        HStack(spacing: Size.space2) {
            if busy { ProgressView().controlSize(.small).accessibilityLabel(UIText(.settingsChecking)) }
            if hasSeveral {
                // O estado de uma conta não vale pelo das outras.
                let summary = model.accountsSummary(of: descriptor.id)
                Pill(text: summary.text, symbol: "person.2", tone: summary.allConnected ? .good : .warning)
            } else { HStack(spacing: Size.space1) {
                StatusGlyph(symbol: state.symbol, tone: state.tone)
                Text(state.label).type(Typo.metadata).foregroundStyle(state.tone.foreground)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(UIText { [label = state.label] text in .settingsStateLabel(label: text(label)) }) }
        }
    }

    private var controls: some View {
        HStack(spacing: Size.space1) {
            if !hasSeveral, let action = state.rowAction { button(action) }
            IconButton(symbol: isExpanded ? "chevron.down" : "chevron.right", label: UIText(.settingsDetailsOfDisplayName(displayName: descriptor.displayName)),
                       size: Size.controlMinHeight, iconSize: Size.iconSmall - 4) { isExpanded.toggle() }
                .accessibilityValue(isExpanded ? UIText(.settingsExpandedPlural) : UIText(.settingsCollapsedPlural))
        }
        .fixedSize()
    }

    private func button(_ action: ConnectorAction) -> some View {
        Button(action.label) { Task { await model.connectors.run(action, on: descriptor.id) } }
            .buttonStyle(WSButtonStyle())
            .disabled(busy)
            .accessibilityLabel(UIText.joined([action.label, .verbatim(descriptor.displayName)], separator: " "))
    }

    @ViewBuilder private var guidance: some View {
        if let text = state.guidance {
            Text(text).type(Typo.metadata).foregroundStyle(state.tone == .error ? Palette.error : Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Detalhes

    private var expanded: some View {
        VStack(alignment: .leading, spacing: Size.space4) {
            VStack(alignment: .leading, spacing: Size.space2) {
                if !descriptor.summary.source.isEmpty {
                    Text(descriptor.summary).type(Typo.metadata).foregroundStyle(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !state.showsGuidanceInRow, !hasSeveral { guidance }
            }
            if hasSeveral { AgentAccountsSection(descriptor: descriptor) } else { details }
            capabilities
            if !fields.isEmpty { configuration }
            // Com várias contas, as ações ficam em cada uma.
            if !hasSeveral { actions }
        }
        .padding(Size.space4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var configuration: some View {
        VStack(alignment: .leading, spacing: Size.space3) {
            Text(UIText(.settingsAdvancedSettings)).type(Typo.label).foregroundStyle(Palette.textSecondary).accessibilityAddTraits(.isHeader)
            ForEach(fields) { field in
                if field.kind == .secret {
                    SecretField(label: UIText(field.label), help: UIText(field.help), placeholder: UIText(field.placeholder),
                                isSaved: savedSecrets.contains(field.key), identifier: "connector-secret-\(field.key)",
                                text: Binding(get: { fieldValues[field.key] ?? "" }, set: { fieldValues[field.key] = $0 }),
                                onCommit: { commit(fields) })
                } else {
                    LabeledField(label: UIText(field.label), help: UIText(field.help), placeholder: UIText(field.placeholder),
                                 text: Binding(get: { fieldValues[field.key] ?? currentValue(field.key) },
                                               set: { fieldValues[field.key] = $0 })) {
                        commit([field])
                    }
                }
            }
            Button(UIText(.settingsApplySettings)) { commit(fields) }
                .buttonStyle(WSButtonStyle())
        }
        // Conectar, desconectar ou trocar a organização muda o que está salvo.
        .task(id: state) { await loadSavedSecrets() }
    }

    @ViewBuilder private var actions: some View {
        let simulated = state.isEstablished ? model.composition.registry.connector(descriptor.id) as? SimulatedServiceConnectorControls : nil
        let acceptsSeveral = model.accounts.acceptsSeveral(descriptor.id)
        if !state.detailActions.isEmpty || simulated != nil || acceptsSeveral {
            FlowLayout(spacing: Size.space2) {
                ForEach(state.detailActions, id: \.self) { button($0) }
                if acceptsSeveral { AddAccountButton(descriptor: descriptor) }
                if let simulated {
                    Button(UIText(.settingsSimulateOffline)) {
                        simulated.simulateOffline()
                        Task { await model.connectors.refresh(descriptor.id) }
                    }
                    .buttonStyle(WSButtonStyle(variant: .quiet))
                }
            }
        }
    }

    @ViewBuilder private var details: some View {
        if let d = state.details {
            ConnectionDetailsGrid(details: d)
        } else if case .offline(let last) = state, let last {
            Text(UIText { [last] text in .settingsCachedDataFrom(date: text(.date(last, .dateTime.day().month(.abbreviated).year().hour().minute()))) })
                .type(Typo.metadata).foregroundStyle(Palette.warning)
        }
    }

    @ViewBuilder private var capabilities: some View {
        let caps = model.connectors.capabilities[descriptor.id]
        if !descriptor.declaredCapabilities.isEmpty {
            VStack(alignment: .leading, spacing: Size.space1) {
                Text(UIText(.settingsCapabilitiesByArea)).type(Typo.label).foregroundStyle(Palette.textSecondary)
                FlowRow {
                    ForEach(descriptor.declaredCapabilities, id: \.self) { cap in
                        switch caps?[cap] {
                        case .available?: Pill(text: cap.label, symbol: "checkmark", tone: .good)
                        case .failed(let error)?: Pill(text: UIText { [label = cap.label] text in .settingsCapabilityFailed(capability: text(label)) }, symbol: "exclamationmark.triangle", tone: .error).help(UIText(error.shownMessage))
                        case .absent(let reason)?: Pill(text: UIText { [label = cap.label] text in .settingsCapabilityAbsent(capability: text(label)) }, symbol: "minus", tone: .neutral).help(reason.map { UIText($0) } ?? .verbatim(""))
                        case nil: Pill(text: cap.label, symbol: "questionmark", tone: .neutral).help(UIText(.settingsAvailabilityIsKnownAfterConnecting))
                        }
                    }
                }
            }
        }
    }

    private func currentValue(_ key: String) -> String {
        model.preferences.connectorSettings[descriptor.id.rawValue]?[key] ?? ""
    }

    private func loadSavedSecrets() async {
        guard let store = model.composition.port(descriptor.id, (any ConnectorSecretsConfigurable).self) else { return }
        var saved: Set<String> = []
        for field in fields where field.kind == .secret {
            if await store.hasSecret(field.key) { saved.insert(field.key) }
        }
        savedSecrets = saved
    }

    /// Grava de uma vez só os campos alterados. O segredo sai da tela assim que é salvo.
    private func commit(_ edited: [ConnectorConfigurationField]) {
        var values: [String: String] = [:]
        for field in edited {
            guard let value = fieldValues[field.key], value != currentValue(field.key) else { continue }
            values[field.key] = value
        }
        guard !values.isEmpty else { return }
        Task {
            if await model.applyConnectorConfiguration(descriptor.id, values) {
                for field in edited where field.kind == .secret { fieldValues[field.key] = nil }
            }
            await loadSavedSecrets()
        }
    }
}

/// Permite à linha oferecer "Simular offline" sem conhecer o tipo concreto.
protocol SimulatedServiceConnectorControls: AnyObject { func simulateOffline() }

struct FlowRow<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        FlowLayout(spacing: Size.space1) { content }
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat

    /// Tamanho natural, ou a largura disponível quando o item sozinho não cabe nela.
    private func size(_ view: LayoutSubview, width: CGFloat) -> CGSize {
        let natural = view.sizeThatFits(.unspecified)
        return natural.width > width ? view.sizeThatFits(ProposedViewSize(width: width, height: nil)) : natural
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for view in subviews {
            let size = size(view, width: width)
            if x > 0, x + size.width > width { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            x += size.width + spacing
            maxX = max(maxX, x)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: min(maxX, width), height: y + rowHeight)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = size(view, width: bounds.width)
            if x > bounds.minX, x + size.width > bounds.maxX { x = bounds.minX; y += rowHeight + spacing; rowHeight = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// O que se sabe da conexão: conta, executável, versão e última verificação.
struct ConnectionDetailsGrid: View {
    let details: ConnectionDetails

    private var rows: [(UIText, UIText?)] {
        let d = details
        return [
            (UIText(.commonAccount), d.account.map(KnownName.account)), (UIText(.settingsHost), d.host.map { .verbatim($0) }), (UIText(.settingsOrganization), d.organization.map { .verbatim($0) }), (UIText(.settingsProject), d.project.map { .verbatim($0) } ?? d.organization.map { _ in UIText(.settingsAllProjectsPATReaches) }),
            (UIText(.settingsExecutable), d.toolPath.map { .verbatim($0) }), (UIText(.settingsVersion), d.toolVersion.map { .verbatim($0) }),
            (UIText(.settingsLastChecked), .date(d.lastChecked, .dateTime.day().month(.abbreviated).year().hour().minute())),
        ]
    }

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: Size.space4, verticalSpacing: Size.space1) {
            ForEach(rows.filter { $0.1 != nil }, id: \.0) { label, value in
                GridRow {
                    Text(label).type(Typo.metadata).foregroundStyle(Palette.textSecondary)
                    Text(value ?? .verbatim("")).type(Typo.metadata).foregroundStyle(Palette.text).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}
