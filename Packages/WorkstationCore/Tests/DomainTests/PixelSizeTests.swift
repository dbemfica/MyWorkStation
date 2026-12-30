import CoreGraphics
import Domain
import Testing

@Suite("Tamanho da imagem na conversa") struct PixelSizeTests {
    @Test func fitsTheBoxWithoutEnlarging() {
        let box = CGSize(width: 800, height: 560)
        #expect(PixelSize(width: 1600, height: 800).fitted(in: box) == CGSize(width: 800, height: 400))
        #expect(PixelSize(width: 560, height: 1120).fitted(in: box) == CGSize(width: 280, height: 560))
        #expect(PixelSize(width: 64, height: 32).fitted(in: box) == CGSize(width: 64, height: 32))
    }
}
