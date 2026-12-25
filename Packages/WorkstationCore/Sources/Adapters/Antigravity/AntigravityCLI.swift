import Foundation
import Domain

enum AntigravityCLI {
    /// Resposta de `agy usage --output-format json`: um limite por janela de cada grupo de modelos.
    static func limits(_ output: String) -> [UsageLimitWindow]? {
        guard let value = try? JSONValue.parse(Data(output.utf8)),
              let groups = value["command"]?["data"]?["groups"]?.array else { return nil }
        let windows = ["weekly": "7 dias", "daily": "24 horas", "5h": "5 horas"]
        return groups.flatMap { group in
            let name = (group["name"]?.string ?? "Modelos").replacingOccurrences(of: " Models", with: "")
            return (group["buckets"]?.array ?? []).compactMap { bucket -> UsageLimitWindow? in
                guard let remaining = bucket["remaining_fraction"]?.number else { return nil }
                let window = bucket["window"]?.string ?? ""
                return UsageLimitWindow(id: "antigravity.\(bucket["id"]?.string ?? name + window)",
                                        label: "\(name) · \(windows[window] ?? window)", usedFraction: 1 - remaining,
                                        resetsAt: bucket["reset_time"]?.string.flatMap(ISO8601DateFormatter.date(flexible:)))
            }
        }
    }
}
