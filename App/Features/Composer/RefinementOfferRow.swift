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
                        Section("Card principal") {
                            ForEach(offer.cards) { card in
                                Button("\(card.originName) · \(card.label) \(card.title)") { start(card) }
                                    .disabled(!model.sessions.canRead(card))
                            }
                        }
                    } label: {
                        Label("Refinar antes de executar", systemImage: "text.magnifyingglass")
                    }
                    .clickableCursor()
                    .menuStyle(.button).buttonStyle(WSButtonStyle(variant: .secondary)).fixedSize()
                    .disabled(offer.block != nil)
                    .help("Escolher o card que será refinado; os outros continuam como contexto")
                } else {
                    Button("Refinar antes de executar", systemImage: "text.magnifyingglass") { start(offer.cards[0]) }
                        .buttonStyle(WSButtonStyle(variant: .secondary))
                        .disabled(offer.block != nil)
                        .help("O agente lê o card, tira dúvidas e propõe uma especificação antes de alterar o projeto")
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
        if !model.sessions.startRefinement(sessionID, card: card) { model.showToast("Não foi possível iniciar o refinamento agora.") }
    }
}

/// Etiqueta do compositor durante o refinamento. Sair pede confirmação.
struct RefiningBadge: View {
    @Environment(AppModel.self) private var model
    let sessionID: SessionID

    var body: some View {
        HStack(spacing: Size.space1) {
            Pill(text: "Refinando", symbol: "text.magnifyingglass", tone: .busy)
                .help("O agente prepara a especificação do card sem implementar")
            IconButton(symbol: "xmark", label: "Sair do refinamento", size: 24) { model.refinementToCancel = sessionID }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("composer-refining-badge")
    }
}

/// Confirmação de saída, com o que acontece com o trabalho feito.
struct RefinementCancelAlert: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content.alert("Encerrar o refinamento?", isPresented: Binding(
            get: { model.refinementToCancel != nil },
            set: { if !$0 { model.refinementToCancel = nil } }
        )) {
            Button("Voltar", role: .cancel) {}
            Button("Encerrar refinamento", role: .destructive) { model.cancelConfirmedRefinement() }
        } message: {
            Text("O turno em andamento é interrompido e a especificação deixa de esperar aprovação. A conversa fica, e nem o projeto nem o card mudam.")
        }
    }
}
