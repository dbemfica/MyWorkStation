import SwiftUI
import Domain
import Application

/// Barra do compositor: anexo, ditado, permissão, modelo e envio, na versão que couber na largura.
struct ComposerTools: View {
    @Environment(AppModel.self) private var model
    let session: AgentSession
    let projection: SessionProjection
    let compact: Bool

    private var submitAction: SendWhileRunning? { model.sessions.pendingSubmitAction(session.id) }
    private var isShell: Bool { projection.draftMode.isShell }
    private var spacing: CGFloat { compact ? Size.space2 : Size.space4 }

    /// Da mais completa à mais estreita. `stacked` tem as mesmas partes de `short`, em duas linhas.
    private enum Version: Int, CaseIterable { case full, short, stacked }

    /// Largura natural de uma parte, com a versão que estava na tela quando foi medida.
    private struct Measure: Equatable {
        var version: Version
        var width: CGFloat
    }

    /// Partes que só existem na versão completa; quando mudam, ela precisa ser medida de novo.
    private struct FitKey: Equatable {
        var selection: AgentSelection
        var permissionMode: PermissionMode
        var font: FontPreferences
        var compact: Bool
    }

    // Uma versão por vez, em vez de `ViewThatFits`: ele remonta todas as versões a cada layout da conversa,
    // e isso travava a tela enquanto o agente respondia.
    @State private var fit = ToolbarFit(versions: Version.allCases.count)
    @State private var inputWidth: CGFloat = 0
    @State private var settingsMeasure: Measure?

    var body: some View {
        let version = Version(rawValue: fit.version) ?? .stacked
        tools(version)
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { fit.setAvailable($0) }
            .onChange(of: FitKey(selection: session.selection, permissionMode: session.permissionMode,
                                 font: model.preferences.font, compact: compact)) { fit.contentChanged() }
    }

    @ViewBuilder private func tools(_ version: Version) -> some View {
        let input = inputActions
            .fixedSize(horizontal: version != .stacked, vertical: false)
            .onGeometryChange(for: CGFloat.self, of: \.size.width) {
                inputWidth = $0
                updateFit()
            }
        let settings = settingsAndSend(showSummary: version == .full)
            .fixedSize(horizontal: version != .stacked, vertical: false)
            .onGeometryChange(for: Measure.self) { Measure(version: version, width: $0.size.width) } action: {
                settingsMeasure = $0
                updateFit()
            }
        if version == .stacked {
            VStack(alignment: .leading, spacing: Size.space2) {
                input
                settings.frame(maxWidth: .infinity, alignment: .trailing)
            }
        } else {
            HStack(spacing: spacing) {
                input
                Spacer(minLength: Size.space2)
                settings
            }
        }
    }

    /// Largura que a versão medida ocupa numa linha.
    private func updateFit() {
        guard inputWidth > 0, let measure = settingsMeasure else { return }
        let version: Version = measure.version == .stacked ? .short : measure.version
        fit.setWidth(inputWidth + measure.width + spacing * 2 + Size.space2, of: version.rawValue)
    }

    private var inputActions: some View {
        HStack(spacing: Size.space2) {
            IconButton(symbol: "paperclip", label: "Anexar arquivos ou imagens") {
                model.chooseAttachments(for: session.id)
            }
            .help("Anexar arquivos ou imagens (também dá para colar ou arrastar para a conversa)")
            DictationControls(session: session)
        }
    }

    private func settingsAndSend(showSummary: Bool) -> some View {
        HStack(spacing: spacing) {
            if model.preferences.showContextMeter, let usage = projection.contextUsage { ContextMeter(usage: usage) }
            HStack(spacing: Size.space1) {
                PermissionModeMenu(session: session, compact: !showSummary)
                ModelTrigger(session: session, showSummary: showSummary)
            }
            .background(Palette.neutralSurface, in: RoundedRectangle(cornerRadius: Size.radiusControl))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("composer-settings")
            if session.status.isActive || session.isAwaitingBackground {
                Button("Interromper", systemImage: "stop.fill") { Task { await model.sessions.cancel(session.id) } }
                    .buttonStyle(WSButtonStyle(variant: .secondary))
                    .help(session.isAwaitingBackground ? "Encerrar o que o agente deixou em segundo plano (⌘ + .)" : "Interromper execução (⌘ + .)")
            }
            Button {
                model.send()
            } label: {
                HStack(spacing: Size.space2) {
                    Text(sendLabel)
                    Image(systemName: sendSymbol)
                }
            }
            .buttonStyle(WSButtonStyle(variant: .primary))
            .disabled(!model.canSubmitDraft(session.id))
            .help(sendHelp)
            .accessibilityHint(sendHelp)
        }
    }

    private var sendLabel: String {
        if isShell { return "Executar" }
        return agentSendLabel
    }
    private var agentSendLabel: String {
        switch submitAction {
        case .queue?: "Na fila"
        case .steer?: "Orientar"
        case nil: "Enviar"
        }
    }
    private var sendSymbol: String {
        if isShell { return "terminal" }
        return agentSendSymbol
    }
    private var agentSendSymbol: String {
        switch submitAction {
        case .queue?: "text.badge.plus"
        case .steer?: "arrow.turn.down.right"
        case nil: "arrow.right"
        }
    }
    private var sendHelp: String {
        if isShell { return "Executar no terminal, sem chamar o agente (Enter)" }
        guard let action = submitAction else {
            return model.sessions.refinementOffer(session.id) == nil ? "Enviar (Enter)" : "Executar diretamente, sem refinar (Enter)"
        }
        let other = model.sessions.pendingSubmitAction(session.id, alternate: true)
        let alternate = other == action ? "" : (other == .steer ? " ⌘ + Enter orienta o turno." : " ⌘ + Enter põe na fila.")
        return (action == .steer ? "Orientar o turno em andamento (Enter)." : "Colocar na fila (Enter); sai quando o turno terminar.") + alternate
    }
}
