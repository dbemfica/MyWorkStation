import SwiftUI
import Domain
import Application

/// Barra do compositor: anexo, ditado, permissão, modelo e envio, na versão que couber na largura.
struct ComposerTools: View {
    @Environment(AppModel.self) private var model
    let session: AgentSession
    let projection: SessionProjection
    let compact: Bool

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
            IconButton(symbol: "paperclip", label: UIText(.composerAttachFilesOrImages)) {
                model.chooseAttachments(for: session.id)
            }
            .help(UIText(.composerAttachFilesOrImagesYouCan))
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
            if session.canInterrupt { interruptButton } else { sendButton }
        }
    }

    /// Ocupa o lugar do envio enquanto a sessão trabalha. O teclado continua enviando: Enter e ⌘ + Enter.
    private var interruptButton: some View {
        Button {
            Task { await model.sessions.cancel(session.id) }
        } label: {
            HStack(spacing: Size.space2) {
                Text(UIText(.composerInterrupt))
                Image(systemName: "xmark")
            }
        }
        .buttonStyle(WSButtonStyle(variant: .interrupt))
        .accessibilityLabel(UIText(.composerInterrupt))
        .help(session.isAwaitingBackground ? UIText(.composerEndWhatTheAgentLeftIn) : UIText(.composerInterruptRun))
    }

    private var sendButton: some View {
        Button {
            model.send()
        } label: {
            HStack(spacing: Size.space2) {
                Text(isShell ? UIText(.composerRun) : UIText(.composerSend))
                Image(systemName: isShell ? "terminal" : "arrow.right")
            }
        }
        .buttonStyle(WSButtonStyle(variant: .primary))
        .disabled(!model.canSubmitDraft(session.id))
        .help(sendHelp)
        .accessibilityHint(sendHelp)
    }

    private var sendHelp: UIText {
        if isShell { return UIText(.composerRunInTheTerminalWithoutCalling) }
        return model.sessions.refinementOffer(session.id) == nil ? UIText(.composerSendEnter) : UIText(.composerRunDirectlyWithoutRefiningEnter)
    }
}
