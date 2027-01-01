import CoreGraphics
import Testing

/// Regras de seguir o fim quando a janela muda de largura. O texto quebra em outras linhas, e a pilha preguiçosa passa
/// por alturas provisórias, até menores que a posição atual, antes de medir o que está à vista.
@Suite struct ScrollFollowWidthTests {
    private func opened(distance: CGFloat) -> ScrollFollow {
        var follow = ScrollFollow()
        _ = follow.update(distanceFromBottom: distance, contentHeight: 17_646, viewportHeight: 544, viewportWidth: 800)
        return follow
    }

    @Test func widthChangeAtTheEndAsksForTheEndUntilItArrives() {
        var follow = opened(distance: 0)
        #expect(!follow.needsEnd)
        #expect(follow.update(distanceFromBottom: -6722, contentHeight: 10_924, viewportHeight: 544, viewportWidth: 600) == true)
        #expect(follow.needsEnd)
        #expect(follow.update(distanceFromBottom: 19_781, contentHeight: 30_705, viewportHeight: 544, viewportWidth: 600) == true)
        #expect(follow.needsEnd)
        // A altura encolhe e a distância aumenta: é a estimativa, não o leitor.
        #expect(follow.update(distanceFromBottom: 19_900, contentHeight: 20_546, viewportHeight: 544, viewportWidth: 600) == true)
        #expect(follow.needsEnd)
        #expect(follow.update(distanceFromBottom: 0, contentHeight: 20_546, viewportHeight: 544, viewportWidth: 600) == true)
        #expect(!follow.needsEnd)
    }

    @Test func readerWhoScrollsUpAfterTheWidthChangeIsNotPulledBack() {
        var follow = opened(distance: 0)
        _ = follow.update(distanceFromBottom: 900, contentHeight: 20_546, viewportHeight: 544, viewportWidth: 600)
        _ = follow.update(distanceFromBottom: 0, contentHeight: 20_546, viewportHeight: 544, viewportWidth: 600)
        #expect(follow.update(distanceFromBottom: 900, contentHeight: 20_546, viewportHeight: 544, viewportWidth: 600) == false)
        #expect(!follow.needsEnd)
    }

    @Test func provisionalHeightDoesNotTakeTheReaderToTheEnd() {
        var follow = opened(distance: 8000)
        #expect(follow.update(distanceFromBottom: -1200, contentHeight: 8_000, viewportHeight: 544, viewportWidth: 600) == false)
        #expect(!follow.needsEnd)
        #expect(follow.update(distanceFromBottom: .infinity, contentHeight: 0, viewportHeight: 0, viewportWidth: 600) == false)
        #expect(!follow.needsEnd)
    }

    @Test func endShownOnlyDuringTheWidthChangeDoesNotCatchTheReader() {
        var follow = opened(distance: 8000)
        _ = follow.update(distanceFromBottom: -2112, contentHeight: 17_715, viewportHeight: 544, viewportWidth: 600)
        #expect(follow.widthChanged)
        #expect(follow.setEndVisible(true) == false)
        #expect(follow.update(distanceFromBottom: 0, contentHeight: 17_715, viewportHeight: 544, viewportWidth: 600) == false)
        #expect(follow.setEndVisible(false) == false)
        _ = follow.update(distanceFromBottom: 8726, contentHeight: 26_441, viewportHeight: 544, viewportWidth: 600)
        #expect(follow.settle() == false)
    }

    @Test func readerLeftAtTheEndByTheNewWidthFollowsIt() {
        var follow = opened(distance: 300)
        _ = follow.update(distanceFromBottom: 0, contentHeight: 14_000, viewportHeight: 544, viewportWidth: 900)
        #expect(follow.setEndVisible(true) == false)
        #expect(follow.settle() == true)
    }

    @Test func contentMeasuredLateInTheNewWidthAsksForTheEndAgain() {
        var follow = opened(distance: 0)
        _ = follow.update(distanceFromBottom: 11_328, contentHeight: 27_217, viewportHeight: 544, viewportWidth: 600)
        _ = follow.update(distanceFromBottom: 0, contentHeight: 28_767, viewportHeight: 544, viewportWidth: 600)
        #expect(follow.update(distanceFromBottom: 775, contentHeight: 29_542, viewportHeight: 544, viewportWidth: 600) == true)
        #expect(follow.needsEnd)
    }

    @Test func growthOutsideAWidthChangeDoesNotAskForTheEnd() {
        var follow = opened(distance: 0)
        _ = follow.update(distanceFromBottom: 900, contentHeight: 20_000, viewportHeight: 544, viewportWidth: 600)
        _ = follow.update(distanceFromBottom: 0, contentHeight: 20_000, viewportHeight: 544, viewportWidth: 600)
        _ = follow.settle()
        _ = follow.update(distanceFromBottom: 300, contentHeight: 20_300, viewportHeight: 544, viewportWidth: 600)
        #expect(!follow.needsEnd)
    }

    @Test func givesUpWhenTheHeightNeverSettles() {
        var follow = opened(distance: 0)
        _ = follow.update(distanceFromBottom: 900, contentHeight: 20_000, viewportHeight: 544, viewportWidth: 600)
        var requests = 0
        for step in 0..<100 {
            _ = follow.update(distanceFromBottom: 900, contentHeight: 20_001 + CGFloat(step % 2), viewportHeight: 544, viewportWidth: 600)
            if follow.needsEnd { requests += 1 }
        }
        #expect(requests <= ScrollFollow.endRequestLimit)
    }
}
