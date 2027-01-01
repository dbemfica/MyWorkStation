import SwiftUI
import Domain

/// Disparos de um relógio a cada `interval`, contados de `start`. Sem intervalo, só o primeiro: nada acorda depois.
struct PacedSchedule: TimelineSchedule {
    let start: Date
    let interval: Duration?

    func entries(from date: Date, mode: Mode) -> AnyIterator<Date> {
        guard let interval else {
            var next: Date? = date
            return AnyIterator { defer { next = nil }; return next }
        }
        let step = interval / .seconds(1)
        var next = start.addingTimeInterval(max(0, (date.timeIntervalSince(start) / step).rounded(.down)) * step)
        return AnyIterator { defer { next.addTimeInterval(step) }; return next }
    }
}

/// Texto que muda com o tempo, no ritmo da janela. Só ele é refeito quando o ritmo muda.
struct PacedTimeline<Content: View>: View {
    @Environment(\.windowPresentation) private var presentation
    let clock: KeyPath<RefreshPace, Duration?>
    let start: Date
    @ViewBuilder let content: (Date) -> Content

    init(_ clock: KeyPath<RefreshPace, Duration?>, from start: Date = .now, @ViewBuilder content: @escaping (Date) -> Content) {
        self.clock = clock
        self.start = start
        self.content = content
    }

    var body: some View {
        TimelineView(PacedSchedule(start: start, interval: (presentation?.pace ?? RefreshPace(.focused))[keyPath: clock])) { context in
            // De volta de uma pausa, a data do relógio pode ser antiga.
            content(max(context.date, Date()))
        }
    }
}

/// Trabalho em andamento, sem progresso conhecido. Só gira na janela em foco; fora dela, um símbolo parado diz o mesmo.
struct ActivitySpinner: View {
    @Environment(\.windowPresentation) private var presentation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Lado do indicador animado neste tamanho, para a troca não mexer no layout.
    private static let side: CGFloat = 10

    var body: some View {
        if presentation?.animates ?? true, !reduceMotion {
            ProgressView().controlSize(.mini)
        } else {
            Color.clear
                .frame(width: Self.side, height: Self.side)
                .overlay { Image(systemName: "circle.dotted").font(.system(size: Self.side, weight: .semibold)).foregroundStyle(Palette.textSecondary) }
                .accessibilityElement()
                .accessibilityLabel(UIText(.dashboardInProgress))
        }
    }
}
