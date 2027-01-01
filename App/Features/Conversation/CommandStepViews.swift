import SwiftUI
import Domain

extension CommandSequence.Phase {
    var label: UIText {
        switch self {
        case .before: UIText(.commandsBefore)
        case .main: UIText(.commandsPhaseMain)
        case .after: UIText(.commandsAfter)
        }
    }
}

extension CommandStepMark {
    /// "Etapa 1 de 3 · Antes".
    var label: UIText { .joined([UIText(.commandsStepPosition(position: "\(position)", total: "\(total)")), phase.label]) }
}

/// Linha compacta acima do resultado de cada etapa de um comando personalizado.
struct CommandStepRow: View {
    let message: Message
    let mark: CommandStepMark

    var body: some View {
        HStack(spacing: Size.space2) {
            Image(systemName: "arrow.turn.down.right").font(.system(size: 11)).foregroundStyle(Palette.textTertiary).accessibilityHidden(true)
            Text(mark.label).type(Typo.metadata).foregroundStyle(Palette.textSecondary).lineLimit(1).fixedSize()
            Text(verbatim: message.text).type(Typo.metadata).foregroundStyle(Palette.text).lineLimit(1).truncationMode(.tail)
            switch message.state {
            case .failed: Pill(text: UIText(.activityStateFailed), symbol: "xmark", tone: .error)
            case .cancelled: Pill(text: UIText(.conversationInterrupted), symbol: "stop.fill", tone: .neutral)
            case .sending, .streaming, .completed: EmptyView()
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, Size.space1)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("command-step")
    }
}
