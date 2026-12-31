import SwiftUI

/// Convite para levar a branch atual à principal. Só aparece quando há commits a levar.
struct GitMergeCard: View {
    @Environment(AppModel.self) private var model
    let root: String

    var body: some View {
        if let offer = model.git.mergeOffer(at: root) {
            HStack(alignment: .top, spacing: Size.space2) {
                Image(systemName: "arrow.triangle.merge").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.accent)
                    .frame(width: 16, height: 18).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Size.space1) {
                    Text(offer.title).type(Typo.label).foregroundStyle(Palette.text)
                    Text(offer.source).type(Typo.metadata).foregroundStyle(Palette.textSecondary).lineLimit(1).truncationMode(.middle)
                        .help(offer.source)
                    Button(offer.actionLabel) { model.git.screen.sheet = .merge(source: offer.source) }
                        .clickableCursor()
                        .buttonStyle(GitSmallButtonStyle(color: Palette.accent))
                        .disabled(model.git.busy.contains(root))
                        .padding(.top, Size.space1)
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: Size.radiusControl).fill(Palette.successSurface))
            .overlay(RoundedRectangle(cornerRadius: Size.radiusControl).strokeBorder(Palette.accent.opacity(0.4)))
            .padding(.horizontal, Size.space3)
            .padding(.bottom, Size.space3)
            .accessibilityElement(children: .contain)
        }
    }
}

extension GitMergeOffer {
    var title: UIText { UIText(.gitCommitsOutside(count: commits, destination: destination)) }
    var actionLabel: UIText { UIText(.gitMergeIntoMenu(destination: destination)) }
}
