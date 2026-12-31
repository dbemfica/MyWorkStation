import Application
import Domain
import SwiftUI

/// Ação secundária do compositor quando há um card escolhido no menu `#`.
struct RefinementOfferRow: View {
    @Environment(AppModel.self) private var model
    let sessionID: SessionID

    var body: some View {
        if let offer = model.sessions.refinementOffer(sessionID) {
            HStack(spacing: Size.space2) {
                if offer.cards.count > 1 {
                    Menu {
                        Section(UIText(.composerMainCard)) {
                            ForEach(offer.cards) { card in
                                Button("\(card.originName) · \(card.label) \(card.title)") { start(card) }
                                    .disabled(!model.sessions.canRead(card))
                            }
                        }
                    } label: {
                        Label(UIText(.composerRefineBeforeRunning), systemImage: "text.magnifyingglass")
                    }
                    .clickableCursor()
                    .menuStyle(.button).buttonStyle(WSButtonStyle(variant: .secondary)).fixedSize()
                    .disabled(offer.block != nil)
                    .help(UIText(.composerChooseTheCardToRefineThe))
                } else {
                    Button(UIText(.composerRefineBeforeRunning), systemImage: "text.magnifyingglass") { start(offer.cards[0]) }
                        .buttonStyle(WSButtonStyle(variant: .secondary))
                        .disabled(offer.block != nil)
                        .help(UIText(.composerTheAgentReadsTheCardClears))
                }
                if let block = offer.block {
                    Text(block.message).type(Typo.metadata).foregroundStyle(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("refinement-offer-block")
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("refinement-offer")
        }
    }

    private func start(_ card: RefinementCardReference) {
        if !model.sessions.startRefinement(sessionID, card: card) { model.showToast(UIText(.composerCouldntStartTheRefinementRightNow)) }
    }
}

/// Etiqueta do compositor durante o refinamento. Sair pede confirmação.
struct RefiningBadge: View {
    @Environment(AppModel.self) private var model
    let sessionID: SessionID

    var body: some View {
        HStack(spacing: Size.space1) {
            Pill(text: UIText(.composerRefining), symbol: "text.magnifyingglass", tone: .busy)
                .help(UIText(.composerTheAgentPreparesTheCardsSpecification))
            IconButton(symbol: "xmark", label: UIText(.composerExitRefinement), size: 24) { model.refinementToCancel = sessionID }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("composer-refining-badge")
    }
}

/// Confirmação de saída, com o que acontece com o trabalho feito.
struct RefinementCancelAlert: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content.alert(UIText(.composerEndTheRefinement), isPresented: Binding(
            get: { model.refinementToCancel != nil },
            set: { if !$0 { model.refinementToCancel = nil } }
        )) {
            Button(UIText(.composerGoBack), role: .cancel) {}
            Button(UIText(.composerEndRefinement), role: .destructive) { model.cancelConfirmedRefinement() }
        } message: {
            Text(UIText(.composerTheCurrentTurnIsInterruptedAnd))
        }
    }
}
