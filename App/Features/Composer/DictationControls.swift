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
            .help(listening ? UIText(.composerStopDictationAndInsertTheText) : UIText { [name = DictationLanguages.name(model.preferences.dictationLocale)] text in .composerDictateIn(language: text(UIText(name))) })
            .accessibilityLabel(listening ? UIText(.composerStopDictation) : UIText(.composerDictate))
            .accessibilityIdentifier("dictation-toggle")

            status

            if listening {
                Button(UIText(.commonCancel)) { Task { await model.dictation.cancel() } }
                    .buttonStyle(WSButtonStyle(variant: .link))
                    .keyboardShortcut(.cancelAction)
                    .help(UIText(.composerCancelAndDiscardTheRecordingEsc))
                    .accessibilityHint(UIText(.composerDiscardsTheAudioWithoutInsertingText))
            }
            if case .modelMissing = phase {
                Button(UIText(.composerDownloadModel)) { Task { await model.dictation.installModel() } }
                    .buttonStyle(WSButtonStyle(variant: .secondary))
                    .help(UIText(.composerDownloadsApplesSpeechModelThroughThe))
            }
        }
    }

    @ViewBuilder private var status: some View {
        switch phase {
        case .listening:
            TimelineView(.periodic(from: .now, by: 1)) { context in
                HStack(spacing: Size.space1) {
                    Image(systemName: "waveform").foregroundStyle(Palette.recording)
                    Text(UIText(.composerListeningDuration(duration: duration(at: context.date))))
                }
                .type(Typo.metadata).foregroundStyle(Palette.text)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(UIText(.composerRecording))
        case .preparing: label(UIText(.composerPreparing))
        case .processing: label(UIText(.composerProcessing))
        case .installingModel(let p):
            HStack(spacing: Size.space2) {
                ProgressView(value: p).frame(width: 80)
                Text("\(Int(p * 100))%").type(Typo.metadata).foregroundStyle(Palette.textSecondary)
            }
            .accessibilityLabel(UIText(.composerDownloadingSpeechModelIntPercent(int: "\(Int(p * 100))")))
        default:
            EmptyView()
        }
    }

    private func label(_ text: UIText) -> some View {
        Text(text).type(Typo.metadata).foregroundStyle(Palette.textSecondary)
    }

    private func duration(at now: Date) -> String {
        guard let start = model.dictation.startedAt else { return "0:00" }
        let s = max(0, Int(now.timeIntervalSince(start)))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
