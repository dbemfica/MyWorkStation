import Testing
import Domain

struct GitChangeTreeTests {
    @Test func groupsNestedFilesWithoutMergingEqualNames() throws {
        let first = GitChange(path: "Sources/Client/demo.swift", group: .pending, code: "M")
        let second = GitChange(path: "Tests/demo.swift", group: .pending, code: "?")
        let tree = GitChangeTree.nodes(for: [second, first])
        #expect(tree.map(\.name) == ["Sources", "Tests"])
        #expect(tree.first?.children?.first?.name == "Client")
        #expect(tree.first?.changes == [first])
        #expect(tree.last?.changes == [second])
    }
}
