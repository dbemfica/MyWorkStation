import SwiftUI
import Domain

/// Parte da tela em que o item aparece. Muda a situação mostrada no card.
enum DashboardSection: Hashable { case plan, reviews, delivered }

/// Indicadores da semana anterior.
enum DashboardMetric: String, CaseIterable, Identifiable {
    case commits, merged, completed, reviewed
    var id: Self { self }

    var title: UIText {
        switch self {
        case .commits: UIText(.dashboardCommits)
        case .merged: UIText(.dashboardMergedPullRequests)
        case .completed: UIText(.dashboardCompletedItems)
        case .reviewed: UIText(.dashboardReviewedPullRequests)
        }
    }

    func count(in summary: DashboardSummary) -> Int {
        switch self {
        case .commits: summary.commits.count
        case .merged: summary.merged.count
        case .completed: summary.completed.count
        case .reviewed: summary.reviewed.count
        }
    }

    func records(in summary: DashboardSummary) -> [DashboardRecord] {
        switch self {
        case .commits:
            summary.commits.map { commit in
                DashboardRecord(title: commit.titleText, metadata: .verbatim("\(commit.service) · \(commit.project) · \(commit.id.prefix(7))"), date: commit.date, url: commit.url)
            }
        case .merged: summary.merged.map(DashboardRecord.init)
        case .completed: summary.completed.map(DashboardRecord.init)
        case .reviewed: summary.reviewed.map(DashboardRecord.init)
        }
    }
}

struct DashboardRecord {
    let title: UIText
    let metadata: UIText
    let date: Date?
    let url: URL?
}

extension DashboardRecord {
    init(_ item: DashboardItem) {
        self.init(title: .verbatim(item.title), metadata: DashboardLabels.metadata(item), date: item.date, url: item.url)
    }
}

struct DashboardChip: Hashable {
    let label: UIText
    let tone: Tone
}

/// Textos do Dashboard, fora das views para serem testados.
enum DashboardLabels {
    static let planTitle = UIText(.dashboardPlanTitle)
    static let planHint = UIText { [planTitle] text in .dashboardGoTo(section: text(planTitle)) }

    /// Legenda do total da semana, sem o número.
    static func workload(_ count: Int) -> UIText { UIText(count == 1 ? .dashboardWorkloadOne : .dashboardWorkloadMany) }

    private static func style(_ timeZone: TimeZone, _ locale: Locale) -> Date.FormatStyle { Date.FormatStyle(locale: locale, timeZone: timeZone) }

    private static func day(_ date: Date, _ timeZone: TimeZone, _ locale: Locale) -> String {
        date.formatted(style(timeZone, locale).day().month(.wide))
    }

    static func day(_ date: Date, timeZone: TimeZone = .current) -> UIText { .formatted { day(date, timeZone, $0) } }

    private static func weekday(_ date: Date, _ timeZone: TimeZone, _ locale: Locale) -> String {
        let name = date.formatted(style(timeZone, locale).weekday(.wide)).replacingOccurrences(of: "-feira", with: "")
        return name.prefix(1).uppercased() + name.dropFirst()
    }

    static func weekday(_ date: Date, timeZone: TimeZone = .current) -> UIText { .formatted { weekday(date, timeZone, $0) } }
    static func shortWeekday(_ date: Date, timeZone: TimeZone = .current) -> UIText { .formatted { String(weekday(date, timeZone, $0).prefix(3)) } }

    static func week(_ week: DashboardWeek, timeZone: TimeZone = .current) -> UIText {
        let start = week.start, last = week.days(timeZone: timeZone).last ?? week.start
        return .formatted { locale in
            let style = style(timeZone, locale), end = day(last, timeZone, locale)
            guard start.formatted(style.month(.wide)) == last.formatted(style.month(.wide)) else { return "\(day(start, timeZone, locale)) – \(end)" }
            // O mês pode vir antes do dia, como em inglês.
            let isMonthFirst = !(end.first?.isNumber ?? true)
            return isMonthFirst ? "\(day(start, timeZone, locale))–\(last.formatted(style.day()))" : "\(start.formatted(style.day()))–\(end)"
        }
    }

    static func updated(_ date: Date, now: Date, timeZone: TimeZone = .current) -> UIText {
        let minutes = Int(now.timeIntervalSince(date) / 60)
        return switch minutes {
        case ..<1: UIText(.dashboardUpdatedNow)
        case ..<60: UIText(.dashboardUpdatedMinutes(minutes: "\(minutes)"))
        case ..<(24 * 60): UIText(.dashboardUpdatedHours(hours: "\(minutes / 60)"))
        default: UIText { text in .dashboardUpdatedOn(day: text(day(date, timeZone: timeZone))) }
        }
    }

    static func metadata(_ item: DashboardItem) -> UIText { .verbatim("\(item.service) · \(item.project) · \(item.kindLabel) \(item.reference)") }

    static func chips(_ item: DashboardItem, in section: DashboardSection, isActive: Bool = false, today: Date,
                      timeZone: TimeZone = .current) -> [DashboardChip] {
        switch section {
        case .reviews: return [DashboardChip(label: item.statusText ?? UIText(.dashboardReviewRequested), tone: .approval)]
        case .delivered: return [DashboardChip(label: item.kind == .pullRequest ? UIText(.dashboardMerged) : UIText(.activityStateCompleted), tone: .good)]
        case .plan:
            if item.kind == .pullRequest { return [DashboardChip(label: item.statusText ?? UIText(.dashboardOpenPullRequest), tone: .approval)] }
            var chips: [DashboardChip] = []
            if isActive || item.phase == .active { chips.append(DashboardChip(label: UIText(.dashboardInProgress), tone: .good)) }
            if let due = item.dueDay(timeZone: timeZone) {
                let short = UIText.formatted { due.formatted(style(timeZone, $0).day().month(.abbreviated)) }
                switch item.dueState(now: today, timeZone: timeZone) {
                case .overdue: chips.append(DashboardChip(label: UIText { text in .dashboardOverdue(day: text(short)) }, tone: .error))
                case .today: chips.append(DashboardChip(label: UIText(.dashboardToday), tone: .warning))
                default: chips.append(DashboardChip(label: short, tone: .neutral))
                }
            }
            return chips
        }
    }

    static func symbol(_ kind: DashboardItem.Kind) -> String {
        switch kind {
        case .issue: "smallcircle.filled.circle"
        case .task: "checkmark.square"
        case .pullRequest: "arrow.triangle.pull"
        }
    }

    static func color(_ source: ConnectorID) -> Color {
        switch source {
        case AppModel.gitHubID: Palette.accent
        case AppModel.azureID: Palette.approval
        default: Palette.sourceTeams
        }
    }
}
