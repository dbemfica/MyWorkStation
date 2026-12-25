/// Aplica `transform` a todos os itens, com no máximo `limit` em andamento, e devolve na ordem de entrada.
public func concurrentMap<Item: Sendable, Output: Sendable>(
    _ items: [Item], limit: Int = 6, _ transform: @escaping @Sendable (Item) async throws -> Output
) async throws -> [Output] {
    try await withThrowingTaskGroup(of: (Int, Output).self) { group in
        var results = [Output?](repeating: nil, count: items.count)
        var next = 0
        func start() {
            guard next < items.count else { return }
            let index = next, item = items[index]
            next += 1
            group.addTask { (index, try await transform(item)) }
        }
        for _ in 0..<max(1, limit) { start() }
        while let (index, output) = try await group.next() {
            results[index] = output
            start()
        }
        return results.compactMap { $0 }
    }
}
