import Domain
import SwiftUI

struct RefinementPublishingHost: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content.interfaceSheet(item: Binding(get: { model.refinementPublisher }, set: { model.refinementPublisher = $0 })) {
            RefinementPublishingSheet(publisher: $0)
        }
    }
}

/// Prévia e confirmação do que será gravado na descrição do card.
struct RefinementPublishingSheet: View {
    @Environment(AppModel.self) private var model
    @Bindable var publisher: RefinementPublisher

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space3) {
            Text(UIText(.refinementUpdateCard)).type(Typo.sectionTitle).accessibilityAddTraits(.isHeader)
            RefinementCardLink(card: publisher.card)
            Text(explanation)
                .type(Typo.caption).foregroundStyle(Palette.textSecondary).fixedSize(horizontal: false, vertical: true)
            if publisher.source?.isPublic == true {
                notice(UIText(.refinementPublicRepository), symbol: "globe")
                    .accessibilityIdentifier("refinement-public-warning")
            }
            Text(UIText(.refinementBlockText)).type(Typo.caption).foregroundStyle(Palette.textSecondary)
            TextEditor(text: $publisher.content)
                .font(.system(size: 13)).frame(minHeight: 140)
                .disabled(publisher.isBusy)
                .accessibilityLabel(UIText(.refinementBlockText))
            if let source = publisher.source, let proposed = publisher.proposed {
                TextDiffView(title: UIText(.refinementDescriptionChange), old: source.original, new: proposed)
            } else if publisher.isBusy {
                HStack(spacing: Size.space2) {
                    ProgressView().controlSize(.small)
                    Text(UIText(.refinementReadingCard)).type(Typo.body)
                }
            }
            if let text = publisher.message ?? publisher.problem { notice(UIText(text), symbol: "exclamationmark.triangle") }
            HStack {
                Spacer()
                Button(UIText(.commonClose)) { model.refinementPublisher = nil }
                    .buttonStyle(WSButtonStyle(variant: .secondary)).keyboardShortcut(.cancelAction).disabled(publisher.isBusy)
                if publisher.isUncertain {
                    Button(UIText(.refinementVerifyOnCard)) { Task { await model.verifyRefinementPublishing() } }
                        .buttonStyle(WSButtonStyle(variant: .primary)).disabled(publisher.isBusy)
                } else if publisher.source == nil {
                    Button(UIText(.conversationTryAgain)) { Task { await model.loadCard(for: publisher) } }
                        .buttonStyle(WSButtonStyle(variant: .primary)).disabled(publisher.isBusy)
                } else {
                    Button(UIText(.refinementSaveToCard)) { Task { await model.confirmRefinementPublishing() } }
                        .buttonStyle(WSButtonStyle(variant: .primary)).disabled(!publisher.canConfirm)
                }
            }
        }
        .padding(Size.space6)
        .frame(width: 640)
        .background(Palette.overlay)
        .interactiveDismissDisabled(publisher.isBusy)
        .task(id: PreviewKey(content: publisher.content, original: publisher.source?.original)) {
            // Uma prévia por pausa na digitação, não por tecla.
            if publisher.proposed != nil { try? await Task.sleep(for: .milliseconds(200)) }
            if !Task.isCancelled { await publisher.refresh() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("refinement-publishing")
    }

    private var explanation: UIText {
        UIText { [account = publisher.account.flatMap { $0.isEmpty ? nil : $0 }] text in
            .refinementPublishingExplanation(account: account ?? text(UIText(.refinementAccountUnknown)))
        }
    }

    private struct PreviewKey: Equatable { let content: String; let original: String? }

    private func notice(_ text: UIText, symbol: String) -> some View {
        Label(text, systemImage: symbol).type(Typo.body).foregroundStyle(Palette.warning).fixedSize(horizontal: false, vertical: true)
    }
}
