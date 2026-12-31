import Foundation
import Domain

/// Textos do Dashboard, curtos para caber no cache.
enum DashboardText {
    static let limit = 600

    static func excerpt(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty else { return nil }
        return text.count > limit ? text.prefix(limit).trimmingCharacters(in: .whitespacesAndNewlines) + "…" : text
    }

    static func firstLine(_ text: String?) -> AppText {
        text?.split(whereSeparator: \.isNewline).first.map { .verbatim(String($0)) } ?? AppText("dashboard.commitWithoutMessage", "Sem mensagem")
    }
}
