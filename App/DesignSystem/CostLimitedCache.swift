/// Valores guardados até um limite de bytes. Ao passar dele, solta os menos usados; um valor maior que o limite não entra.
struct CostLimitedCache<Key: Hashable, Value> {
    private(set) var size = 0
    private let limit: Int
    private var entries: [Key: (value: Value, cost: Int, use: Int)] = [:]
    private var clock = 0

    init(limit: Int) { self.limit = limit }

    mutating func value(for key: Key) -> Value? {
        guard let entry = entries[key] else { return nil }
        clock += 1
        entries[key]?.use = clock
        return entry.value
    }

    mutating func store(_ value: Value, for key: Key, cost: Int) {
        if let old = entries.removeValue(forKey: key) { size -= old.cost }
        guard cost <= limit else { return }
        clock += 1
        entries[key] = (value, cost, clock)
        size += cost
        while size > limit, let oldest = entries.min(by: { $0.value.use < $1.value.use }) {
            entries[oldest.key] = nil
            size -= oldest.value.cost
        }
    }

    mutating func removeAll() {
        entries = [:]
        size = 0
    }
}
