import Foundation

public struct TurnTiming: Hashable, Sendable, Codable {
    public enum Outcome: String, Hashable, Sendable, Codable {
        case completed, failed, interrupted
    }

    public let startedAt: Date
    public private(set) var endedAt: Date?
    public private(set) var outcome: Outcome?

    public init(startedAt: Date) { self.startedAt = startedAt }

    public mutating func finish(_ outcome: Outcome, at date: Date) {
        guard endedAt == nil else { return }
        endedAt = date
        self.outcome = outcome
    }

    public func duration(at date: Date, isActive: Bool) -> TimeInterval? {
        let end = endedAt ?? (isActive ? date : nil)
        return end.map { max(0, $0.timeIntervalSince(startedAt)) }
    }
}
