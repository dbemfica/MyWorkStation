import SwiftUI
import AppKit
import Adapters

/// Miniaturas prontas para a tela. Prepara uma por vez fora da thread principal, divide o pedido entre as linhas que
/// mostram a mesma imagem e guarda os resultados até um limite de memória.
@MainActor
final class ThumbnailStore {
    struct Request: Hashable, Sendable {
        let source: ImageThumbnailSource
        /// Área em pixels, já com a escala da tela.
        let width: Int
        let height: Int
        let fills: Bool

        init(source: ImageThumbnailSource, box: CGSize, scale: CGFloat, fills: Bool = false) {
            self.source = source
            width = max(1, Int((box.width * scale).rounded(.up)))
            height = max(1, Int((box.height * scale).rounded(.up)))
            self.fills = fills
        }
    }

    typealias Loader = @Sendable (Request) async -> CGImage?

    static let shared = ThumbnailStore(limit: 64_000_000)

    private var images: CostLimitedCache<Request, CGImage>
    private var sizes: CostLimitedCache<Data, CGSize?>
    private var loads: [Request: Task<CGImage?, Never>] = [:]
    private let loader: Loader
    private let pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)

    /// Bytes ocupados pelos bitmaps e pelos originais que servem de chave.
    var size: Int { images.size }

    init(limit: Int, loader: @escaping Loader = ThumbnailStore.prepare) {
        images = CostLimitedCache(limit: limit)
        sizes = CostLimitedCache(limit: limit / 4)
        self.loader = loader
        pressure.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.removeAll() } }
        pressure.activate()
    }

    /// Miniatura já pronta, se houver.
    func image(for request: Request) -> CGImage? { images.value(for: request) }

    func load(_ request: Request) async -> CGImage? {
        if let image = image(for: request) { return image }
        // Tarefa própria: a linha que sai da tela não cancela a outra que espera a mesma imagem.
        let load = loads[request] ?? Task {
            let image = await loader(request)
            loads[request] = nil
            if let image {
                let source = if case .data(let data) = request.source { data.count } else { 0 }
                images.store(image, for: request, cost: image.bytesPerRow * image.height + source)
            }
            return image
        }
        loads[request] = load
        return await load.value
    }

    /// Tamanho em pontos, lido uma vez do cabeçalho para reservar o espaço; `nil` quando os dados não são uma imagem.
    func size(of data: Data) -> CGSize? {
        if let known = sizes.value(for: data) { return known }
        let size = NSImage(data: data)?.size
        sizes.store(size, for: data, cost: data.count)
        return size
    }

    func removeAll() {
        images.removeAll()
        sizes.removeAll()
    }

    nonisolated private static func prepare(_ request: Request) async -> CGImage? {
        await Preparer.shared.make(request)
    }

    /// Um ator: uma decodificação de cada vez.
    private actor Preparer {
        static let shared = Preparer()
        func make(_ request: Request) -> CGImage? {
            ImageThumbnail.make(from: request.source, width: request.width, height: request.height, fills: request.fills)
        }
    }
}

/// Entrega a miniatura ao conteúdo; `nil` enquanto ela não chega ou quando a imagem não abre.
struct ThumbnailView<Content: View>: View {
    @Environment(\.displayScale) private var displayScale
    let source: ImageThumbnailSource
    let box: CGSize
    var fills = false
    @ViewBuilder let content: (CGImage?) -> Content
    @State private var loaded: (request: ThumbnailStore.Request, image: CGImage?)?

    var body: some View {
        let request = ThumbnailStore.Request(source: source, box: box, scale: displayScale, fills: fills)
        // O resultado só vale para o pedido que o gerou.
        let image = loaded?.request == request ? loaded?.image : ThumbnailStore.shared.image(for: request)
        content(image)
            .task(id: request) {
                guard loaded?.request != request else { return }
                let image = await ThumbnailStore.shared.load(request)
                if !Task.isCancelled { loaded = (request, image) }
            }
    }
}

/// Prévia de imagem dentro de uma área, com o espaço reservado antes de a miniatura chegar.
struct PreviewImage: View {
    let source: ImageThumbnailSource
    let size: CGSize
    let box: CGSize

    var body: some View {
        ThumbnailView(source: source, box: box) { image in
            Color.clear
                .aspectRatio(size.width / max(1, size.height), contentMode: .fit)
                .overlay { if let image { Image(decorative: image, scale: 1).resizable() } }
        }
        .frame(maxWidth: box.width, maxHeight: box.height, alignment: .leading)
        .accessibilityElement()
        .accessibilityAddTraits(.isImage)
    }
}
