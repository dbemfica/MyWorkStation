import Foundation
import Domain

enum AntigravityCLI {
    /// Resposta de `agy usage --output-format json`: um limite por janela de cada grupo de modelos.
    static func limits(_ output: String) -> [UsageLimitWindow]? {
        guard let value = try? JSONValue.parse(Data(output.utf8)),
              let groups = value["command"]?["data"]?["groups"]?.array else { return nil }
        let windows: [String: AppText] = ["weekly": .days(7), "daily": .hours(24), "5h": .hours(5)]
        return groups.flatMap { group in
            let given = group["name"]?.string?.replacingOccurrences(of: " Models", with: "")
            let name = given ?? "Modelos"
            let title = given.map { AppText.verbatim($0) } ?? AppText("quota.models", "Modelos")
            return (group["buckets"]?.array ?? []).compactMap { bucket -> UsageLimitWindow? in
                guard let remaining = bucket["remaining_fraction"]?.number else { return nil }
                let window = bucket["window"]?.string ?? ""
                return UsageLimitWindow(id: "antigravity.\(bucket["id"]?.string ?? name + window)",
                                        label: .joined([title, windows[window] ?? .verbatim(window)], separator: " · "), usedFraction: 1 - remaining,
                                        resetsAt: bucket["reset_time"]?.string.flatMap(ISO8601DateFormatter.date(flexible:)))
            }
        }
    }
}
