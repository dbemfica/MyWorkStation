import Testing

/// Ordem dos avisos num salto único da rolagem. No macOS 27 a medida chega antes de o marcador do fim sair da tela,
/// e nenhuma outra medida vem depois.
@Suite struct ScrollFollowOrderTests {
    private func atTheVisibleEnd() -> ScrollFollow {
        var follow = ScrollFollow()
        _ = follow.update(distanceFromBottom: 0, contentHeight: 3930, viewportHeight: 492)
        _ = follow.setEndVisible(true)
        return follow
    }

    @Test func readerWhoJumpsAwayStopsFollowingWhenTheEndLeavesLast() {
        var follow = atTheVisibleEnd()
        #expect(follow.update(distanceFromBottom: 900, contentHeight: 3930, viewportHeight: 492) == true)
        #expect(follow.setEndVisible(false) == false)
        // A resposta seguinte não puxa quem ficou lendo mais acima.
        #expect(follow.update(distanceFromBottom: 1762, contentHeight: 4792, viewportHeight: 492) == false)
    }

    @Test func growthMeasuredBeforeTheEndLeavesKeepsFollowing() {
        var follow = atTheVisibleEnd()
        #expect(follow.update(distanceFromBottom: 300, contentHeight: 4230, viewportHeight: 492) == true)
        #expect(follow.setEndVisible(false) == true)
    }

    @Test func composerMeasuredBeforeTheEndLeavesKeepsFollowing() {
        var follow = atTheVisibleEnd()
        #expect(follow.update(distanceFromBottom: 124, contentHeight: 3930, viewportHeight: 368) == true)
        #expect(follow.setEndVisible(false) == true)
    }

    @Test func wrongEstimateWithAVisibleEndIsNotTheReaderLeaving() {
        var follow = ScrollFollow()
        _ = follow.update(distanceFromBottom: 361, contentHeight: 3932, viewportHeight: 368)
        _ = follow.setEndVisible(true)
        _ = follow.update(distanceFromBottom: 361, contentHeight: 3930, viewportHeight: 368)
        // O fim sai porque o conteúdo cresceu; a medida do crescimento chega depois.
        #expect(follow.setEndVisible(false) == true)
        #expect(follow.update(distanceFromBottom: 600, contentHeight: 4169, viewportHeight: 368) == true)
    }

    @Test func returningTowardsTheEndForgetsTheJump() {
        var follow = atTheVisibleEnd()
        _ = follow.update(distanceFromBottom: 900, contentHeight: 3930, viewportHeight: 492)
        _ = follow.update(distanceFromBottom: 0, contentHeight: 3930, viewportHeight: 492)
        #expect(follow.setEndVisible(false) == true)
    }
}
