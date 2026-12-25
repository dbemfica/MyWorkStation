import SwiftUI
import Domain
import Application

/// Controles de ditado do compositor: Ditar/Parar, Cancelar, instalação do modelo e estado.
struct DictationControls: View {
    @Environment(AppModel.self) private var model
    let session: AgentSession

    private var phase: DictationPhase { model.dictation.phase(for: session.id) }
    private var listening: Bool { model.dictation.isListening(session.id) }

    var body: some View {
        HStack(spacing: Size.space2) {
            Button {
                Task { await model.dictation.toggle(session: session.id, localeID: model.preferences.dictationLocale) }
            } label: {
                Image(systemName: listening ? "stop.fill" : "mic")
                    .font(.system(size: Size.iconSmall))
                    .foregroundStyle(listening ? Palette.onRecording : Palette.textSecondary)
                    .frame(width: Size.controlHeight, height: Size.controlHeight)
                    .contentShape(Rectangle())
                    .background(Circle().fill(listening ? Palette.recording : .clear))
            }
            .clickableCursor()
            .buttonStyle(.plain)
            .disabled(phase == .preparing || phase == .processing)
            .help(listening ? "Parar ditado e inserir o texto para revisão" : "Ditar em \(DictationLanguages.name(model.preferences.dictationLocale))")
            .accessibilityLabel(listening ? "Parar ditado" : "Ditar")
            .accessibilityIdentifier("dictation-toggle")

            status

            if listening {
                Button("Cancelar") { Task { await model.dictation.cancel() } }
                    .buttonStyle(WSButtonStyle(variant: .link))
                    .keyboardShortcut(.cancelAction)
                    .help("Cancelar e descartar a captura (Esc)")
                    .accessibilityHint("Descarta o áudio sem inserir texto")
            }
            if case .modelMissing = phase {
                Button("Baixar modelo") { Task { await model.dictation.installModel() } }
                    .buttonStyle(WSButtonStyle(variant: .secondary))
                    .help("Baixa o modelo de fala da Apple pelo sistema. Depois de instalado, funciona sem rede.")
            }
        }
    }

    @ViewBuilder private var status: some View {
        switch phase {
        case .listening:
            TimelineView(.periodic(from: .now, by: 1)) { context in
                HStack(spacing: Size.space1) {
                    Image(systemName: "waveform").foregroundStyle(Palette.recording)
                    Text("Ouvindo… \(duration(at: context.date))")
                }
                .type(Typo.metadata).foregroundStyle(Palette.text)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Gravando")
        case .preparing: label("Preparando…")
        case .processing: label("Processando…")
        case .installingModel(let p):
            HStack(spacing: Size.space2) {
                ProgressView(value: p).frame(width: 80)
                Text("\(Int(p * 100))%").type(Typo.metadata).foregroundStyle(Palette.textSecondary)
            }
            .accessibilityLabel("Baixando modelo de fala, \(Int(p * 100)) por cento")
        default:
            EmptyView()
        }
    }

    private func label(_ text: String) -> some View {
        Text(text).type(Typo.metadata).foregroundStyle(Palette.textSecondary)
    }

    private func duration(at now: Date) -> String {
        guard let start = model.dictation.startedAt else { return "0:00" }
        let s = max(0, Int(now.timeIntervalSince(start)))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
