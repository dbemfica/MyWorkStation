/// Tags de um card, separadas entre as mostradas e as resumidas em `+N`.
public struct TagList: Hashable, Sendable {
    public let shown: [String]
    public let hidden: [String]

    public init(shown: [String], hidden: [String]) {
        self.shown = shown
        self.hidden = hidden
    }

    /// `limit` nulo mostra todas.
    public init(_ tags: [String], limit: Int?) {
        var seen = Set<String>()
        let unique = tags.filter { seen.insert($0).inserted }
        let count = limit ?? unique.count
        self.init(shown: Array(unique.prefix(count)), hidden: Array(unique.dropFirst(count)))
    }
}
