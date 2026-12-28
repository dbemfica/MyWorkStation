import SwiftUI
import Domain

/// Parte da tela em que o item aparece. Muda a situação mostrada no card.
enum DashboardSection: Hashable { case plan, reviews, delivered }

/// Indicadores da semana anterior.
enum DashboardMetric: String, CaseIterable, Identifiable {
    case commits, merged, completed, reviewed
    var id: Self { self }

    var title: String {
        switch self {
        case .commits: "Commits"
        case .merged: "PRs mesclados"
        case .completed: "Itens concluídos"
        case .reviewed: "PRs revisados"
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
                DashboardRecord(title: commit.title, metadata: "\(commit.service) · \(commit.project) · \(commit.id.prefix(7))", date: commit.date, url: commit.url)
            }
        case .merged: summary.merged.map(DashboardRecord.init)
        case .completed: summary.completed.map(DashboardRecord.init)
        case .reviewed: summary.reviewed.map(DashboardRecord.init)
        }
    }
}

struct DashboardRecord {
    let title: String
    let metadata: String
    let date: Date?
    let url: URL?
}

extension DashboardRecord {
    init(_ item: DashboardItem) {
        self.init(title: item.title, metadata: DashboardLabels.metadata(item), date: item.date, url: item.url)
    }
}

struct DashboardChip: Hashable {
    let text: String
    let tone: Tone
}

/// Textos do Dashboard, fora das views para serem testados.
enum DashboardLabels {
    static let planTitle = "Minhas tarefas e PRs"
    static let planHint = "Ir para \(planTitle)"

    /// Legenda do total da semana, sem o número.
    static func workload(_ count: Int) -> String { count == 1 ? "tarefa ou PR" : "tarefas e PRs" }

    private static let locale = Locale(identifier: "pt_BR")

    private static func style(_ timeZone: TimeZone) -> Date.FormatStyle { Date.FormatStyle(locale: locale, timeZone: timeZone) }

    static func day(_ date: Date, timeZone: TimeZone = .current) -> String { date.formatted(style(timeZone).day().month(.wide)) }

    static func weekday(_ date: Date, timeZone: TimeZone = .current) -> String {
        let name = date.formatted(style(timeZone).weekday(.wide)).replacingOccurrences(of: "-feira", with: "")
        return name.prefix(1).uppercased() + name.dropFirst()
    }

    static func week(_ week: DashboardWeek, timeZone: TimeZone = .current) -> String {
        let last = week.days(timeZone: timeZone).last ?? week.start
        let month = style(timeZone).month(.wide)
        guard week.start.formatted(month) == last.formatted(month) else {
            return "\(day(week.start, timeZone: timeZone)) – \(day(last, timeZone: timeZone))"
        }
        return "\(week.start.formatted(style(timeZone).day()))–\(day(last, timeZone: timeZone))"
    }

    static func updated(_ date: Date, now: Date, timeZone: TimeZone = .current) -> String {
        let minutes = Int(now.timeIntervalSince(date) / 60)
        return switch minutes {
        case ..<1: "Atualizado agora"
        case ..<60: "Atualizado há \(minutes) min"
        case ..<(24 * 60): "Atualizado há \(minutes / 60) h"
        default: "Atualizado em \(day(date, timeZone: timeZone))"
        }
    }

    static func metadata(_ item: DashboardItem) -> String { "\(item.service) · \(item.project) · \(item.kindLabel) \(item.reference)" }

    static func chips(_ item: DashboardItem, in section: DashboardSection, isActive: Bool = false, today: Date,
                      timeZone: TimeZone = .current) -> [DashboardChip] {
        switch section {
        case .reviews: return [DashboardChip(text: item.status ?? "Revisão pedida", tone: .approval)]
        case .delivered: return [DashboardChip(text: item.kind == .pullRequest ? "Mesclado" : "Concluído", tone: .good)]
        case .plan:
            if item.kind == .pullRequest { return [DashboardChip(text: item.status ?? "PR aberto", tone: .approval)] }
            var chips: [DashboardChip] = []
            if isActive || item.phase == .active { chips.append(DashboardChip(text: "Em andamento", tone: .good)) }
            if let due = item.dueDay(timeZone: timeZone) {
                let short = due.formatted(style(timeZone).day().month(.abbreviated))
                switch item.dueState(now: today, timeZone: timeZone) {
                case .overdue: chips.append(DashboardChip(text: "Atrasado · \(short)", tone: .error))
                case .today: chips.append(DashboardChip(text: "Hoje", tone: .warning))
                default: chips.append(DashboardChip(text: short, tone: .neutral))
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
