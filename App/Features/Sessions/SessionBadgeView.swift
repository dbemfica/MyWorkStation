import SwiftUI
import Domain
import Application

extension SessionBadge.Kind {
    var label: UIText {
        switch self {
        case .connecting: UIText(.sessionConnecting)
        case .offline: UIText(.commonOffline)
        case .preparing: UIText(.sessionPreparing)
        case .working: UIText(.sessionWorking)
        case .goal: UIText(.sessionGoal)
        case .waiting: UIText(.sessionWaiting)
        case .approval: UIText(.sessionApproval)
        case .input: UIText(.sessionQuestion)
        case .plan: UIText(.sessionPlanReady)
        case .failed: UIText(.sessionFailed)
        case .limited: UIText(.sessionLimited)
        case .woke: UIText(.sessionWokeUp)
        case .done: UIText(.sessionDone)
        }
    }

    var symbol: String {
        switch self {
        case .connecting: "bolt.horizontal.fill"
        case .offline: "bolt.slash.fill"
        case .preparing, .working: "circle.dashed"
        case .goal: "scope"
        case .waiting: "circle.dotted.circle"
        case .approval: "exclamationmark.shield.fill"
        case .input: "questionmark.circle.fill"
        case .plan: "list.bullet.clipboard.fill"
        case .failed, .limited: "exclamationmark.circle.fill"
        case .woke: "alarm.fill"
        case .done: "checkmark.circle.fill"
        }
    }

    var color: Color {
        switch self {
        case .connecting, .offline, .waiting: Palette.textSecondary
        case .preparing, .working, .goal, .woke: Palette.info
        case .approval, .limited: Palette.warning
        case .input, .plan: Palette.input
        case .failed: Palette.error
        case .done: Palette.success
        }
    }

    var isAnimated: Bool { self == .preparing || self == .working || self == .goal }
}

/// Status no canto superior direito do card: ícone, rótulo e, durante a execução, o cronômetro.
struct SessionBadgeView: View {
    let badge: SessionBadge
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.windowPresentation) private var window

    var body: some View {
        HStack(spacing: Size.space1) {
            Image(systemName: badge.kind.symbol)
                .font(.system(size: 11, weight: .semibold))
                .symbolEffect(.pulse, isActive: badge.kind.isAnimated && !reduceMotion && window?.animates != false)
            Text(badge.kind.label)
            if let since = badge.since {
                PacedTimeline(\.elapsed) { now in
                    Text(SessionBadge.durationLabel(now.timeIntervalSince(since)))
                        .monospacedDigit()
                }
            }
        }
        .type(Typo.caption)
        .fontWeight(.semibold)
        .foregroundStyle(badge.kind.color)
        .lineLimit(1)
        .fixedSize()
        .accessibilityHidden(true)
    }
}

extension SessionCardStatus {
    /// Texto lido pelo leitor de tela.
    var label: UIText {
        switch self {
        case .badge(let badge): badge.kind.label
        case .duration(let time, _): UIText { text in .sessionDoneIn(duration: SessionBadge.durationLabel(time)) }
        }
    }
}

/// Canto superior direito do card: o status ou, na sessão concluída, quanto a tarefa demorou.
struct SessionCardStatusView: View {
    let status: SessionCardStatus

    var body: some View {
        switch status {
        case .badge(let badge):
            SessionBadgeView(badge: badge)
        case .duration(let time, let isNew):
            HStack(spacing: Size.space1) {
                if isNew { Image(systemName: SessionBadge.Kind.done.symbol).font(.system(size: 11, weight: .semibold)) }
                Text(SessionBadge.durationLabel(time)).monospacedDigit()
            }
            .type(Typo.caption)
            .fontWeight(isNew ? .semibold : .regular)
            .foregroundStyle(isNew ? SessionBadge.Kind.done.color : Palette.textSecondary)
            .lineLimit(1)
            .fixedSize()
            .accessibilityHidden(true)
        }
    }
}
