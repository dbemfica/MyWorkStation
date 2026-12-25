import Testing

/// Regras de seguir o fim quando a pilha preguiçosa erra a altura estimada da conversa.
@Suite struct ScrollFollowPinTests {
    private func atTheEnd() -> ScrollFollow {
        var follow = ScrollFollow()
        _ = follow.update(distanceFromBottom: 0, contentHeight: 3000, viewportHeight: 500)
        return follow
    }

    @Test func aVisibleEndWinsOverTheEstimatedDistance() {
        var follow = ScrollFollow()
        #expect(follow.update(distanceFromBottom: 361, contentHeight: 3932, viewportHeight: 368) == false)
        #expect(follow.setEndVisible(true) == true)
        // A distância estimada muda, mas o fim continua à vista.
        #expect(follow.update(distanceFromBottom: 361, contentHeight: 3930, viewportHeight: 368) == true)
    }

    @Test func readerWhoScrollsAwayFromAVisibleEndStopsFollowing() {
        var follow = atTheEnd()
        _ = follow.setEndVisible(true)
        _ = follow.setEndVisible(false)
        #expect(follow.update(distanceFromBottom: 200, contentHeight: 3000, viewportHeight: 500) == false)
    }

    @Test func lateGrowthThatHidesTheEndKeepsFollowing() {
        var follow = atTheEnd()
        _ = follow.setEndVisible(true)
        _ = follow.setEndVisible(false)
        #expect(follow.update(distanceFromBottom: 300, contentHeight: 3300, viewportHeight: 500) == true)
    }

    @Test func keepsFollowingWhenTheComposerTakesSpace() {
        var follow = atTheEnd()
        #expect(follow.update(distanceFromBottom: 120, contentHeight: 3000, viewportHeight: 380) == true)
    }

    @Test func keepsFollowingWhileTheEndGetsCloser() {
        var follow = atTheEnd()
        #expect(follow.update(distanceFromBottom: 900, contentHeight: 3900, viewportHeight: 500) == true)
        #expect(follow.update(distanceFromBottom: 360, contentHeight: 3900, viewportHeight: 500) == true)
        // Voltar a se afastar sem nada ter crescido é o leitor subindo.
        #expect(follow.update(distanceFromBottom: 500, contentHeight: 3900, viewportHeight: 500) == false)
        #expect(follow.update(distanceFromBottom: 400, contentHeight: 3900, viewportHeight: 500) == false)
    }
}
