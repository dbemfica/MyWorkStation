import Testing
@testable import Application

@Suite("Ordem das recargas do catálogo")
struct LoadOrderTests {
    @Test func olderLoadDoesNotReplaceANewerOne() {
        var order = LoadOrder()
        let old = order.begin(), new = order.begin()
        let published = [order.accepts(new), order.accepts(old)]
        #expect(published == [true, false])
    }

    /// Uma recarga lenta não segura o resultado de outra que começou antes e já terminou.
    @Test func loadsFinishingInOrderAreAllPublished() {
        var order = LoadOrder()
        let first = order.begin(), second = order.begin()
        let published = [order.accepts(first), order.accepts(second)]
        #expect(published == [true, true])
    }
}
