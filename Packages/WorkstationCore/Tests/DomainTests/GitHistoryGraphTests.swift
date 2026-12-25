import Testing
import Domain

struct GitHistoryGraphTests {
    @Test func mergeKeepsBothParentLanesUntilTheyConverge() {
        let commits = [
            GitCommit(id: "merge", parents: ["left", "right"], references: "", subject: ""),
            GitCommit(id: "left", parents: ["base"], references: "", subject: ""),
            GitCommit(id: "right", parents: ["base"], references: "", subject: ""),
            GitCommit(id: "base", parents: [], references: "", subject: ""),
        ]
        let graph = GitHistoryGraph(commits: commits)
        #expect(graph.rows.map(\.lane) == [0, 0, 1, 0])
        #expect(graph.rows.first?.outgoing == [0, 1])
        #expect(graph.rows[2].outgoing == [0])
    }
}
