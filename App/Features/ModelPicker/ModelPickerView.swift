import SwiftUI
import Domain
import Application

/// Seletor de agente e modelo (`.model-picker`): provedores à esquerda, busca e modelos
/// no centro, raciocínio à direita, velocidade e favoritos conforme capacidades.
struct ModelPickerView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let sessionID: SessionID

    @State private var query = ""
    @State private var provider: ProviderFilter = .favorites
    @State private var highlighted: String?
    @FocusState private var searchFocused: Bool

    enum ProviderFilter: Hashable { case favorites, agent(ConnectorID) }

    var session: AgentSession? { model.sessions.info(sessionID) }

    var results: [ModelDescriptor] {
        let catalog = model.sessions.catalog
        if !query.trimmingCharacters(in: .whitespaces).isEmpty { return ModelSearch.filter(catalog, query: query) }
        switch provider {
        case .favorites: return model.sessions.favorites.compactMap { id in catalog.first { $0.id == id } }
        case .agent(let id): return catalog.filter { $0.providerID == id }
        }
    }

    var activeModel: ModelDescriptor? { session.flatMap { model.sessions.model(for: $0.selection) } }

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space2) {
            searchRow
                .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 7) {
                column("Agentes", width: 150) { providers }
                Divider().overlay(Palette.separator)
                column("Modelos", width: nil) { models }
                Divider().overlay(Palette.separator)
                column("Raciocínio", width: 128) { efforts }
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
                highlighted = s.selection.modelID
            }
            searchFocused = true
        }
        .onKeyPress(.downArrow) { moveHighlight(1); return .handled }
        .onKeyPress(.upArrow) { moveHighlight(-1); return .handled }
        .onKeyPress(.return) {
            if let id = highlighted, let m = results.first(where: { $0.id == id }) { select(m, close: true) }
            return .handled
        }
        .onKeyPress(.escape) { dismiss(); return .handled }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Selecionar agente e modelo")
    }

    private var searchRow: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(Palette.textSecondary)
            TextField("Buscar modelos…", text: $query)
                .textFieldStyle(.plain)
                .type(Typo.body)
                .focused($searchFocused)
                .accessibilityLabel("Buscar modelos")
                .onChange(of: query) { _, _ in highlighted = results.first?.id }
            if !query.isEmpty {
                IconButton(symbol: "xmark.circle.fill", label: "Limpar busca", size: 28) { query = "" }
            }
            IconButton(symbol: "xmark", label: "Fechar seletor de modelos", size: 29) { dismiss() }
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

    private func column<Content: View>(_ title: String, width: CGFloat?, @ViewBuilder content: () -> Content) -> some View {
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
        PickerOption(label: "Favoritos", symbol: "star", isSelected: provider == .favorites && query.isEmpty) {
            provider = .favorites; query = ""
        }
        ForEach(model.agentDescriptors) { descriptor in
            let available = model.sessions.isRuntimeAvailable(descriptor.id)
            PickerOption(label: model.agentShortName(descriptor.id),
                         detail: descriptor.isSimulated ? "Simulado" : available ? nil : "Não conectado",
                         symbol: "sparkles",
                         iconAsset: ModelProviderIcon.asset(for: descriptor.id),
                         isSelected: provider == .agent(descriptor.id) && query.isEmpty) {
                provider = .agent(descriptor.id); query = ""
            }
        }
    }

    @ViewBuilder private var models: some View {
        if results.isEmpty {
            Text(emptyMessage).type(Typo.metadata).foregroundStyle(Palette.textSecondary).padding(6)
                .accessibilityAddTraits(.updatesFrequently)
        }
        ForEach(results) { entry in
            let favorite = model.sessions.favorites.contains(entry.id)
            HStack(spacing: 1) {
                PickerOption(label: entry.displayName,
                             detail: query.isEmpty && provider != .favorites ? entry.detail : "\(model.agentShortName(entry.providerID)) · \(entry.vendor)",
                             iconAsset: ModelProviderIcon.asset(for: entry),
                             isSelected: entry.id == session?.selection.modelID && entry.providerID == session?.selection.providerID,
                             isHighlighted: highlighted == entry.id,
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
                .help(favorite ? "Remover dos favoritos: \(entry.displayName)" : "Favoritar: \(entry.displayName)")
                .accessibilityLabel(favorite ? "Remover dos favoritos: \(entry.displayName)" : "Favoritar: \(entry.displayName)")
                .accessibilityAddTraits(favorite ? .isSelected : [])
            }
        }
    }

    private var emptyMessage: String {
        if !query.isEmpty { return "Nenhum modelo encontrado." }
        switch provider {
        case .favorites: return "Nenhum modelo favorito."
        case .agent(let id):
            return model.sessions.providerNotes[id] ?? "Nenhum modelo disponível para esta conta."
        }
    }

    @ViewBuilder private var efforts: some View {
        if let active = activeModel, results.contains(where: { $0.id == active.id }), let session {
            if active.efforts.isEmpty {
                Text("Este modelo usa o raciocínio padrão.").type(Typo.metadata).foregroundStyle(Palette.textSecondary).padding(6)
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
            Text("Selecione um modelo para ver as opções.").type(Typo.metadata).foregroundStyle(Palette.textSecondary).padding(6)
        }
    }

    private var footer: some View {
        HStack(spacing: 4) {
            if let active = activeModel, active.speeds.count > 1, let session {
                Text("Velocidade").type(Typo.metadata).foregroundStyle(Palette.textSecondary)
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
            Text("↑ ↓ navegar · Enter selecionar · Esc fechar").type(Typo.caption).foregroundStyle(Palette.textSecondary)
        }
        .padding(.top, 7)
        .padding(.horizontal, 2)
        .overlay(alignment: .top) { Rectangle().fill(Palette.separator).frame(height: 1) }
    }

    private func moveHighlight(_ delta: Int) {
        let ids = results.map(\.id)
        guard !ids.isEmpty else { return }
        let current = highlighted.flatMap { ids.firstIndex(of: $0) } ?? -1
        highlighted = ids[(current + delta + ids.count) % ids.count]
    }

    private func select(_ entry: ModelDescriptor, close: Bool) {
        guard entry.isAvailable, let session else { return }
        let adjustments = model.sessions.setSelection(session.id, AgentSelection(
            providerID: entry.providerID, modelID: entry.id, effort: session.selection.effort, speed: session.selection.speed))
        highlighted = entry.id
        if !adjustments.isEmpty {
            model.showToast("Opções ajustadas para \(entry.displayName): " + adjustments.map(describe).joined(separator: "; ") + ".")
        }
        if close { dismiss() }
    }

    private func describe(_ adjustment: AgentSelection.Adjustment) -> String {
        switch adjustment {
        case .effortRemoved: "raciocínio padrão do modelo"
        case .effortChanged(_, let to): "raciocínio \(EffortLabel.text(to))"
        case .speedRemoved: "velocidade padrão"
        case .speedChanged(_, let to): "velocidade \(SpeedLabel.text(to))"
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
        Image(imageName)
            .renderingMode(asset == "AntigravityMark" ? .original : .template)
            .resizable()
            .scaledToFit()
            .frame(width: 15, height: 15)
            .accessibilityHidden(true)
    }
}

/// Opção do seletor (`.model-option`).
struct PickerOption: View {
    let label: String
    var detail: String?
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
