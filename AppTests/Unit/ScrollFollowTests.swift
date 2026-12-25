import Testing

@Suite struct ScrollFollowTests {
    @Test func staysFollowingWhenContentGrowsAtTheBottom() {
        var follow = ScrollFollow()
        _ = follow.update(distanceFromBottom: 0, contentHeight: 1000)
        // O conteúdo cresceu e o scroll ainda não acompanhou: não deixa de seguir.
        #expect(follow.update(distanceFromBottom: 120, contentHeight: 1120) == true)
    }

    @Test func stopsFollowingWhenUserScrollsUp() {
        var follow = ScrollFollow()
        _ = follow.update(distanceFromBottom: 0, contentHeight: 1000)
        #expect(follow.update(distanceFromBottom: 300, contentHeight: 1000) == false)
    }

    @Test func resumesFollowingWhenUserReturnsToBottom() {
        var follow = ScrollFollow()
        _ = follow.update(distanceFromBottom: 300, contentHeight: 1000)
        #expect(follow.update(distanceFromBottom: 10, contentHeight: 1000) == true)
    }

    @Test func contentGrowthDoesNotStartFollowingWhenReadingAbove() {
        var follow = ScrollFollow()
        _ = follow.update(distanceFromBottom: 300, contentHeight: 1000)
        #expect(follow.update(distanceFromBottom: 420, contentHeight: 1120) == false)
    }
}
