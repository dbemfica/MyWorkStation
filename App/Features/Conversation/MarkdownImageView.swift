import SwiftUI

struct MarkdownImageView: View {
    @Environment(AppModel.self) private var model
    let url: URL
    let alternative: String

    private var label: UIText { alternative.isEmpty ? UIText(.conversationResponseImage) : .verbatim(alternative) }

    var body: some View {
        AsyncImage(url: url) { phase in
            if let image = phase.image {
                Button { model.imagePreview = ImagePreview(title: label, source: .remote(url)) } label: {
                    image.resizable().scaledToFit().frame(maxWidth: 320, maxHeight: 320, alignment: .leading)
                }
                .clickableCursor()
                .buttonStyle(.plain)
                .focusRing()
                .help(UIText(.conversationOpenImage))
                .accessibilityLabel(Text(label))
                .accessibilityHint(UIText(.conversationOpenEnlargedImage))
            } else if phase.error != nil {
                Link(destination: url) {
                    Text(label).type(Typo.answer).underline()
                }
                .clickableCursor()
            } else {
                Text(label).type(Typo.answer).foregroundStyle(Palette.textSecondary)
            }
        }
    }
}
