public struct GitHistoryGraph: Sendable {
    public struct Row: Sendable {
        public let lane: Int
        public let outgoing: [Int]
        public let through: [Connection]
        /// Algum commit acima leva a este; a ponta de uma branch não tem.
        public let hasChild: Bool
    }

    public struct Connection: Sendable {
        public let from: Int
        public let to: Int
    }

    public let rows: [Row]
    public let laneCount: Int

    public init(commits: [GitCommit]) {
        var active: [String] = []
        var result: [Row] = []
        var width = 1
        for commit in commits {
            let hasChild = active.contains(commit.id)
            if !hasChild { active.append(commit.id) }
            guard let lane = active.firstIndex(of: commit.id) else { continue }
            let previous = active
            active.remove(at: lane)
            var insertion = lane
            for parent in commit.parents where !active.contains(parent) {
                active.insert(parent, at: insertion)
                insertion += 1
            }
            let connections = previous.enumerated().compactMap { index, id in
                active.firstIndex(of: id).map { Connection(from: index, to: $0) }
            }
            result.append(Row(lane: lane, outgoing: commit.parents.compactMap { active.firstIndex(of: $0) },
                              through: connections, hasChild: hasChild))
            width = max(width, previous.count, active.count)
        }
        rows = result
        laneCount = width
    }
}
