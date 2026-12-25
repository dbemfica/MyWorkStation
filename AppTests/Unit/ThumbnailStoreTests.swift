import CoreGraphics
import Foundation
import Synchronization
import Testing
import Adapters

/// Cada miniatura é preparada uma vez, dividida entre as linhas e guardada até um limite de memória.
@MainActor
@Suite("Miniaturas")
struct ThumbnailStoreTests {
    private final class Loader: Sendable {
        let requests = Mutex<[ThumbnailStore.Request]>([])
        let open = Mutex(true)
        func load(_ request: ThumbnailStore.Request) async -> CGImage? {
            requests.withLock { $0.append(request) }
            while !open.withLock({ $0 }) { try? await Task.sleep(for: .milliseconds(2)) }
            return bitmap(width: request.width, height: request.height)
        }
    }

    private func request(_ byte: UInt8, side: CGFloat = 10, scale: CGFloat = 1) -> ThumbnailStore.Request {
        .init(source: .data(Data([byte])), box: CGSize(width: side, height: side), scale: scale)
    }

    @Test("duas linhas dividem o pedido, cancelar uma atende a outra, e depois nada é relido")
    func sharesOneLoad() async {
        let loader = Loader()
        loader.open.withLock { $0 = false }
        let store = ThumbnailStore(limit: 1_000_000, loader: loader.load)
        let first = Task { await store.load(request(1)) }
        let second = Task { await store.load(request(1)) }
        for _ in 0..<300 where loader.requests.withLock({ $0.isEmpty }) { try? await Task.sleep(for: .milliseconds(2)) }
        first.cancel()
        loader.open.withLock { $0 = true }
        #expect(await second.value != nil)
        _ = await store.load(request(1))
        #expect(store.image(for: request(1)) != nil)
        #expect(loader.requests.withLock { $0.count } == 1)
    }

    @Test("conteúdo, tamanho ou escala diferentes são outra miniatura")
    func identityIncludesContentAndSize() async {
        let loader = Loader()
        let store = ThumbnailStore(limit: 1_000_000, loader: loader.load)
        for r in [request(1), request(2), request(1, side: 20), request(1, scale: 2)] { _ = await store.load(r) }
        // 20 pontos a 1x e 10 pontos a 2x dão os mesmos pixels.
        #expect(loader.requests.withLock { $0.count } == 3)
    }

    @Test("a memória respeita o limite, e o que foi solto volta a ser preparado")
    func respectsTheLimit() async {
        let loader = Loader()
        let cost = bitmap(width: 10, height: 10).map { $0.bytesPerRow * $0.height + 1 } ?? 0
        let store = ThumbnailStore(limit: cost * 2, loader: loader.load)
        for i in 1...3 { _ = await store.load(request(UInt8(i))) }
        #expect(store.size <= cost * 2)
        #expect(store.image(for: request(1)) == nil)
        #expect(store.image(for: request(3)) != nil)
        #expect(await store.load(request(9, side: 100)) != nil)
        #expect(store.image(for: request(9, side: 100)) == nil)
        store.removeAll()
        #expect(store.size == 0)
    }

    @Test("dados que não são imagem não têm tamanho")
    func invalidDataHasNoSize() {
        let store = ThumbnailStore(limit: 1000)
        #expect(store.size(of: Data("texto".utf8)) == nil)
        #expect(store.size(of: Data("texto".utf8)) == nil)
    }
}

private nonisolated func bitmap(width: Int, height: Int) -> CGImage? {
    CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
}
