import Testing
import Domain

@Suite("Tags mostradas num card")
struct TagListTests {
    @Test("sem limite, ou dentro dele, mostra todas")
    func showsAll() {
        #expect(TagList(["a", "b", "c"], limit: nil) == TagList(shown: ["a", "b", "c"], hidden: []))
        #expect(TagList(["a", "b", "c"], limit: 3) == TagList(shown: ["a", "b", "c"], hidden: []))
        #expect(TagList([], limit: 3) == TagList(shown: [], hidden: []))
    }

    @Test("acima do limite, separa as que ficam de fora")
    func hidesTheRest() {
        #expect(TagList(["a", "b", "c", "d", "e"], limit: 3) == TagList(shown: ["a", "b", "c"], hidden: ["d", "e"]))
    }

    @Test("tag repetida aparece uma vez")
    func removesDuplicates() {
        #expect(TagList(["a", "b", "a"], limit: 2) == TagList(shown: ["a", "b"], hidden: []))
    }
}
