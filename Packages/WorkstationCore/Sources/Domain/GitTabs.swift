/// Abas abertas de um repositório.
public struct GitTabs: Hashable, Sendable {
    public static let limit = 6

    public enum Item: Hashable, Sendable, Identifiable {
        case change(GitChange)
        case revision(GitRevision)

        public enum ID: Hashable, Sendable { case change(GitChange.ID), revision(commit: String, path: String?) }

        public var id: ID {
            switch self {
            case .change(let change): .change(change.id)
            case .revision(let revision): .revision(commit: revision.id, path: revision.file?.path)
            }
        }

        public var title: String {
            switch self {
            case .change(let change): change.name
            case .revision(let revision): String(revision.id.prefix(7))
            }
        }
    }

    public private(set) var items: [Item] = []
    private var selection: Item.ID?

    public init() {}

    public var selected: Item? { items.first { $0.id == selection } }

    /// Abre ou seleciona. Ao passar do limite, a aba mais antiga fora de `keeping` fecha.
    public mutating func open(_ item: Item, keeping: Set<Item.ID> = []) {
        selection = item.id
        guard !items.contains(where: { $0.id == item.id }) else { return }
        items.append(item)
        if items.count > Self.limit, let oldest = items.firstIndex(where: { $0.id != item.id && !keeping.contains($0.id) }) { items.remove(at: oldest) }
    }

    public mutating func close(_ item: Item) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items.remove(at: index)
        if selection == item.id { selection = items.isEmpty ? nil : items[min(index, items.count - 1)].id }
    }

    /// Acompanha o status: a aba segue o arquivo entre os grupos e fecha quando a alteração deixa de existir.
    public mutating func reconcile(with status: GitStatus) {
        let position = items.firstIndex { $0.id == selection }
        var kept: [Item] = []
        var next: Item.ID?
        for (index, item) in items.enumerated() {
            var current = item
            if case .change(let change) = item {
                guard let updated = status.reviewSelection(after: change) else { continue }
                current = .change(updated)
            }
            if index == position { next = current.id }
            if !kept.contains(where: { $0.id == current.id }) { kept.append(current) }
        }
        if next == nil, let position { next = kept.isEmpty ? nil : kept[min(position, kept.count - 1)].id }
        items = kept
        selection = next
    }
}
