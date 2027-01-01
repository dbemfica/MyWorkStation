import SwiftUI
import Domain
import Application

/// Seletor de agente e modelo (`.model-picker`): provedores à esquerda, com uma linha por conta, busca e modelos
/// no centro, raciocínio à direita, velocidade e favoritos conforme capacidades.
struct ModelPickerView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let sessionID: SessionID

    @State private var query = ""
    @State private var provider: ModelPickerCatalog.Filter = .favorites
    /// Conta da linha escolhida; `nil` é a que a conversa usaria.
    @State private var chosen: AgentAccountRef?
    @State private var highlighted: String?
    @FocusState private var searchFocused: Bool

    var session: AgentSession? { model.sessions.info(sessionID) }

    var results: [ModelDescriptor] {
        // Uma conta que a conversa não pode usar oferece uma conversa nova em vez de modelos.
        let state = state
        guard state.blockedAccount == nil else { return [] }
        return ModelPickerCatalog(catalog: model.sessions.catalog, favorites: model.sessions.favorites,
                                  account: { model.sessions.preferredAccount(for: $0, in: sessionID) })
            .models(query: query, filter: provider, selectedAccount: state.modelAccount?.accountID, selectedProvider: state.modelAccount?.providerID)
    }

    private var state: ModelPickerState {
        ModelPickerState(query: query, filter: provider, chosen: chosen,
                         account: { model.sessions.preferredAccount(for: $0, in: sessionID) },
                         canSelect: { model.sessions.canSelect(sessionID, $0) })
    }

    var activeModel: ModelDescriptor? { session.flatMap { model.sessions.model(for: $0.selection) } }

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space2) {
            searchRow
                .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 7) {
                column(UIText(.composerAgents), width: 150) { providers }
                Divider().overlay(Palette.separator)
                column(UIText(.composerModels), width: nil) { models }
                Divider().overlay(Palette.separator)
                column(UIText(.composerReasoning), width: 128) { efforts }
            }
            .frame(maxHeight: .infinity)
            footer
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Size.space3)
        .frame(width: Size.pickerWidth, height: Size.pickerMaxHeight - 40)
        .background(Palette.overlay)
        .onAppear {
            if let s = session {
                provider = model.sessions.favorites.isEmpty || !model.sessions.favorites.contains(s.selection.modelID)
                    ? .agent(s.selection.providerID) : .favorites
                highlighted = model.sessions.model(for: s.selection)?.catalogID
            }
            searchFocused = true
        }
        .onKeyPress(.downArrow) { moveHighlight(1); return .handled }
        .onKeyPress(.upArrow) { moveHighlight(-1); return .handled }
        .onKeyPress(.return) {
            if let id = highlighted, let m = results.first(where: { $0.catalogID == id }) { select(m, close: true) }
            return .handled
        }
        .onKeyPress(.escape) { dismiss(); return .handled }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(UIText(.composerSelectAgentAndModel))
    }

    private var searchRow: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(Palette.textSecondary)
            TextField(UIText(.composerSearchModels), text: $query)
                .textFieldStyle(.plain)
                .type(Typo.body)
                .focused($searchFocused)
                .accessibilityLabel(UIText(.composerSearchModels114))
                .onChange(of: query) { _, _ in highlighted = results.first?.catalogID }
            if !query.isEmpty {
                IconButton(symbol: "xmark.circle.fill", label: UIText(.composerClearSearch), size: 28) { query = "" }
            }
            IconButton(symbol: "xmark", label: UIText(.composerCloseModelPicker), size: 29) { dismiss() }
        }
        .padding(.horizontal, Size.space2)
        .frame(minHeight: Size.controlHeight)
        .background(RoundedRectangle(cornerRadius: Size.radiusControl).fill(Palette.rail))
        .overlay {
            RoundedRectangle(cornerRadius: Size.radiusControl)
                .strokeBorder(searchFocused ? Palette.accent.opacity(0.55) : Palette.separator)
                .allowsHitTesting(false)
        }
    }

    private func column<Content: View>(_ title: UIText, width: CGFloat?, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.textSecondary)
                .padding(.horizontal, 6).padding(.vertical, 5)
                .accessibilityAddTraits(.isHeader)
            // O OpenCode pode listar centenas de modelos: só as linhas visíveis são montadas.
            ScrollView { LazyVStack(alignment: .leading, spacing: 2) { content() } }
        }
        .frame(width: width)
        .frame(maxWidth: width == nil ? .infinity : width, alignment: .leading)
    }

    @ViewBuilder private var providers: some View {
        PickerOption(label: UIText(.composerFavorites), symbol: "star", isSelected: provider == .favorites && query.isEmpty) {
            chosen = state.modelAccount
            provider = .favorites; query = ""
        }
        let selected = state.selectedRow
        ForEach(model.agentDescriptors) { descriptor in
            ForEach(model.pickerAgents(of: descriptor)) { agent in
                PickerOption(label: .verbatim(agent.name),
                             detail: agent.detail,
                             symbol: "sparkles",
                             iconAsset: ModelProviderIcon.asset(for: descriptor.id),
                             isSelected: selected == agent.ref) {
                    provider = .agent(descriptor.id); query = ""; chosen = agent.ref
                }
            }
        }
    }

    /// A conversa já tem turnos em outra conta: em vez de trocar, abre outra conversa.
    private func newConversationOffer(_ ref: AgentAccountRef) -> some View {
        let name = model.accounts.nameText(of: ref)
        let current = model.accounts.nameText(of: AgentAccountRef(ref.providerID, model.sessions.preferredAccount(for: ref.providerID, in: sessionID)))
        return VStack(alignment: .leading, spacing: Size.space3) {
            Text(UIText { text in .composerConversationUsesAccount(name: text(UIText(current))) }).type(Typo.body)
            Text(UIText(.composerTheNewConversationKeepsTheProject)).type(Typo.metadata).foregroundStyle(Palette.textSecondary)
            Button(UIText { text in .composerNewConversationWithAccount(name: text(UIText(name))) }) { model.startConversation(from: sessionID, with: ref) }
                .buttonStyle(WSButtonStyle(variant: .primary))
                .disabled(!model.sessions.isRuntimeAvailable(ref))
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(6)
    }

    private func favoriteLabel(_ entry: ModelDescriptor, _ favorite: Bool) -> UIText {
        let name = KnownName.model(entry.displayName)
        return favorite ? UIText { text in .composerRemoveFromFavoritesDisplayName(displayName: text(name)) }
            : UIText { text in .composerAddToFavoritesDisplayName(displayName: text(name)) }
    }

    @ViewBuilder private var models: some View {
        if let blockedAccount = state.blockedAccount {
            newConversationOffer(blockedAccount)
        } else if results.isEmpty {
            Text(emptyMessage).type(Typo.metadata).foregroundStyle(Palette.textSecondary).padding(6)
                .accessibilityAddTraits(.updatesFrequently)
        }
        ForEach(results, id: \.catalogID) { entry in
            let favorite = model.sessions.favorites.contains(entry.id)
            HStack(spacing: 1) {
                PickerOption(label: KnownName.model(entry.displayName),
                             detail: query.isEmpty && provider != .favorites ? entry.detail.map { .verbatim($0) }
                                 : .joined([model.agentLabel(AgentAccountRef(entry.providerID, entry.accountID ?? .main)), .verbatim(entry.vendor)]),
                             iconAsset: ModelProviderIcon.asset(for: entry),
                             isSelected: entry.catalogID == activeModel?.catalogID,
                             isHighlighted: highlighted == entry.catalogID,
                             isDisabled: !entry.isAvailable) {
                    select(entry, close: entry.efforts.isEmpty && entry.speeds.count <= 1)
                }
                Button {
                    model.sessions.toggleFavorite(entry.id)
                } label: {
                    Image(systemName: favorite ? "star.fill" : "star")
                        .font(.system(size: 12))
                        .foregroundStyle(favorite ? Palette.warning : Palette.textSecondary)
                        .frame(width: 29, height: 29)
                        .contentShape(Rectangle())
                }
                .clickableCursor()
                .buttonStyle(.plain)
                .focusRing()
                .help(favoriteLabel(entry, favorite))
                .accessibilityLabel(favoriteLabel(entry, favorite))
                .accessibilityAddTraits(favorite ? .isSelected : [])
            }
        }
    }

    private var emptyMessage: UIText {
        if !query.isEmpty { return UIText(.composerNoModelsFound) }
        switch provider {
        case .favorites: return UIText(.composerNoFavoriteModels)
        case .agent(let id):
            let open = state.openAccount ?? AgentAccountRef(id, .main)
            if model.accounts.hasSeveral(id), !model.sessions.isRuntimeAvailable(open) {
                return UIText { [name = model.accounts.nameText(of: open)] text in .composerConnectAccountInSettings(name: text(UIText(name))) }
            }
            return model.sessions.catalogNote(open).map { UIText($0) } ?? UIText(.composerNoModelsAvailableForThisAccount)
        }
    }

    @ViewBuilder private var efforts: some View {
        if let active = activeModel, results.contains(where: { $0.catalogID == active.catalogID }), let session {
            if active.efforts.isEmpty {
                Text(UIText(.composerThisModelUsesTheDefaultReasoning)).type(Typo.metadata).foregroundStyle(Palette.textSecondary).padding(6)
            } else {
                ForEach(active.efforts, id: \.self) { level in
                    PickerOption(label: EffortLabel.text(level), isSelected: session.selection.effort == level) {
                        var s = session.selection
                        s.effort = level
                        model.sessions.setSelection(session.id, s)
                    }
                }
            }
        } else {
            Text(UIText(.composerSelectAModelToSeeThe)).type(Typo.metadata).foregroundStyle(Palette.textSecondary).padding(6)
        }
    }

    private var footer: some View {
        HStack(spacing: 4) {
            if let active = activeModel, active.speeds.count > 1, let session {
                Text(UIText(.composerSpeed)).type(Typo.metadata).foregroundStyle(Palette.textSecondary)
                ForEach(active.speeds, id: \.self) { speed in
                    Button(SpeedLabel.text(speed)) {
                        var s = session.selection
                        s.speed = speed
                        model.sessions.setSelection(session.id, s)
                    }
                    .buttonStyle(WSButtonStyle(variant: .secondary, isSelected: (session.selection.speed ?? active.speeds.first) == speed))
                }
            }
            Spacer()
            Text(UIText(.composerNavigateEnterSelectEscClose)).type(Typo.caption).foregroundStyle(Palette.textSecondary)
        }
        .padding(.top, 7)
        .padding(.horizontal, 2)
        .overlay(alignment: .top) { Rectangle().fill(Palette.separator).frame(height: 1) }
    }

    private func moveHighlight(_ delta: Int) {
        let ids = results.map(\.catalogID)
        guard !ids.isEmpty else { return }
        let current = highlighted.flatMap { ids.firstIndex(of: $0) } ?? -1
        highlighted = ids[(current + delta + ids.count) % ids.count]
    }

    private func select(_ entry: ModelDescriptor, close: Bool) {
        guard entry.isAvailable, let session else { return }
        let adjustments = model.sessions.setSelection(session.id, AgentSelection(
            providerID: entry.providerID, accountID: entry.accountID, modelID: entry.id, effort: session.selection.effort, speed: session.selection.speed))
        highlighted = entry.catalogID
        if !adjustments.isEmpty {
            let changes = UIText.joined(adjustments.map(describe), separator: "; ")
            model.showToast(UIText { text in .composerOptionsAdjusted(model: text(KnownName.model(entry.displayName)), changes: text(changes)) })
        }
        if close { dismiss() }
    }

    private func describe(_ adjustment: AgentSelection.Adjustment) -> UIText {
        switch adjustment {
        case .effortRemoved: UIText(.composerModelDefaultReasoning)
        case .effortChanged(_, let to): UIText { [label = EffortLabel.text(to)] text in .composerReasoningChanged(level: text(label)) }
        case .speedRemoved: UIText(.composerDefaultSpeed)
        case .speedChanged(_, let to): UIText { [label = SpeedLabel.text(to)] text in .composerSpeedChanged(level: text(label)) }
        }
    }
}

struct ModelProviderIcon: View {
    let asset: String
    var usesDesktopMark = false

    static func asset(for id: ConnectorID) -> String? {
        switch id {
        case ConnectorID("codex"): "OpenAIMark"
        case ConnectorID("claude-code"): "AnthropicMark"
        case ConnectorID("github-copilot"): "GitHubMark"
        case ConnectorID("antigravity"): "AntigravityMark"
        case ConnectorID("opencode"): "OpenCodeMark"
        default: nil
        }
    }

    static func asset(for model: ModelDescriptor) -> String? {
        switch model.vendor {
        case "OpenAI": "ChatGPTModelMark"
        default: asset(for: model.providerID)
        }
    }

    private var imageName: String {
        // A marca do Claude sempre usa a variante de desktop, pintada no laranja oficial.
        if asset == "AnthropicMark" { return "ClaudeDesktopMark" }
        guard usesDesktopMark else { return asset }
        return switch asset {
        case "OpenAIMark": "ChatGPTModelMark"
        case "AnthropicMark": "ClaudeDesktopMark"
        case "GitHubMark": "CopilotDesktopMark"
        default: asset
        }
    }

    private let claudeOrange = Color(red: 217.0 / 255, green: 119.0 / 255, blue: 87.0 / 255)

    var body: some View {
        if usesDesktopMark || asset == "AnthropicMark" {
            mark.foregroundStyle(asset == "AnthropicMark" ? claudeOrange : .white)
        } else {
            mark
        }
    }

    private var mark: some View {
        Image(appAsset: imageName)
            .renderingMode(asset == "AntigravityMark" ? .original : .template)
            .resizable()
            .scaledToFit()
            .frame(width: 15, height: 15)
            .accessibilityHidden(true)
    }
}

/// Opção do seletor (`.model-option`).
struct PickerOption: View {
    let label: UIText
    var detail: UIText?
    var symbol: String?
    var iconAsset: String?
    var isSelected: Bool
    var isHighlighted = false
    var isDisabled = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let iconAsset {
                    ModelProviderIcon(asset: iconAsset, usesDesktopMark: true)
                } else if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 12))
                        .frame(width: 15)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(label).type(Typo.body).lineLimit(2)
                    if let detail { Text(detail).type(Typo.caption).foregroundStyle(Palette.textSecondary).lineLimit(2) }
                }
                Spacer(minLength: 0)
                if isSelected { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)) }
            }
            .foregroundStyle(isSelected ? Palette.accent : Palette.text)
            .padding(.horizontal, 6)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 7).fill(isSelected ? Palette.selection : (hovering || isHighlighted) ? Palette.hover : .clear))
            .contentShape(Rectangle())
        }
        .clickableCursor()
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.5 : 1)
        .onHover { hovering = $0 }
        .focusRing(radius: 7)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
