import SwiftUI

/// Abre a modal de imagem sobre a janela. Fica fora do corpo da raiz: só esta parte lê a imagem aberta.
struct ImagePreviewHost: ViewModifier {
    @Environment(AppModel.self) private var model
    @State private var window = CGSize.zero

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGSize.self) { $0.size } action: { window = $0 }
            .interfaceSheet(item: Binding(get: { model.imagePreview }, set: { model.imagePreview = $0 })) {
                ImagePreviewSheet(preview: $0, size: ImagePreview.sheetSize(in: window))
            }
    }
}

struct ImagePreviewSheet: View {
    private enum Phase { case loading, ready(CGImage), failed }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale
    let preview: ImagePreview
    let size: CGSize
    @State private var phase = Phase.loading

    var body: some View {
        VStack(spacing: Size.space3) {
            HStack(spacing: Size.space3) {
                Text(preview.title).type(Typo.sectionTitle).lineLimit(1).truncationMode(.middle).help(preview.title)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button(UIText(.commonClose)) { dismiss() }
                    .buttonStyle(WSButtonStyle(variant: .secondary))
                    .keyboardShortcut(.cancelAction)
            }
            image.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(Size.space4)
        .frame(width: size.width, height: size.height)
        .background(Palette.overlay)
    }

    @ViewBuilder private var image: some View {
        switch preview.source {
        case .local(let source):
            Group {
                switch phase {
                case .loading: ProgressView()
                case .ready(let image):
                    // Até um ponto por pixel: aproveita a modal sem estourar imagens pequenas.
                    shown(Image(decorative: image, scale: 1))
                        .frame(maxWidth: CGFloat(image.width), maxHeight: CGFloat(image.height))
                case .failed: unavailable
                }
            }
            .task {
                let image = await ImagePreview.load(source, width: Int(size.width * displayScale), height: Int(size.height * displayScale))
                if !Task.isCancelled { phase = image.map(Phase.ready) ?? .failed }
            }
        case .remote(let url):
            AsyncImage(url: url) { phase in
                if let image = phase.image { shown(image) } else if phase.error != nil { unavailable } else { ProgressView() }
            }
        }
    }

    private func shown(_ image: Image) -> some View {
        image.resizable().scaledToFit()
            .accessibilityElement()
            .accessibilityAddTraits(.isImage)
            .accessibilityLabel(UIText { [title = preview.title] text in .commonEnlargedImageTitle(title: text(title)) })
    }

    private var unavailable: some View {
        Text(UIText(.commonCouldntOpenTheImage)).type(Typo.body).foregroundStyle(Palette.textSecondary)
    }
}
