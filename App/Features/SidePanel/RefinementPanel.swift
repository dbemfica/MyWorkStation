import Application
import Domain
import SwiftUI

/// Aba do refinamento: especificação, revisões, dúvidas dispensadas e limites da leitura do card.
struct RefinementPanel: View {
    @Environment(AppModel.self) private var model
    let projection: SessionProjection
    /// `nil` acompanha a revisão mais recente.
    @State private var chosen: Int?

    var body: some View {
        let _ = BodyCounter.hit("RefinementPanel")
        ScrollView {
            VStack(alignment: .leading, spacing: Size.space4) {
                if let refinement = projection.refinement {
                    header(refinement)
                    if !refinement.limits.notices.isEmpty { section("Limites da leitura", refinement.limits.notices) }
                    if !refinement.dismissedQuestions.isEmpty { section("Perguntas dispensadas", refinement.dismissedQuestions) }
                    RefinementChanges(changes: refinement.changes)
                    revisions(refinement)
                } else {
                    EmptyState(message: "Esta sessão não tem refinamento.", detail: "Cite um card com # e escolha Refinar antes de executar.")
                }
            }
            .padding(Size.space4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Refinamento")
        .accessibilityIdentifier("refinement-panel")
    }

    private func header(_ refinement: RequirementRefinement) -> some View {
        VStack(alignment: .leading, spacing: Size.space1) {
            Text(RefinementText.title(refinement.phase, replyIsQuestion: refinement.replyIsQuestion)).type(Typo.bodyEmphasis)
                .accessibilityAddTraits(.isHeader)
            RefinementCardLink(card: refinement.card)
            if let approval = refinement.approval {
                caption("Revisão \(approval.revision) aprovada em \(approval.date.formatted(date: .abbreviated, time: .shortened))")
            }
            if let publication = refinement.publication {
                caption("Revisão \(publication.revision) gravada no card em \(publication.date.formatted(date: .abbreviated, time: .shortened))")
            }
        }
    }

    @ViewBuilder private func revisions(_ refinement: RequirementRefinement) -> some View {
        if let revision = refinement.revisions.first(where: { $0.number == chosen }) ?? refinement.latestRevision {
            if refinement.revisions.count > 1 {
                Picker("Revisão", selection: Binding(get: { revision.number }, set: { chosen = $0 == refinement.latestRevision?.number ? nil : $0 })) {
                    ForEach(refinement.revisions.reversed()) { Text("Revisão \($0.number)").tag($0.number) }
                }
                .clickableCursor()
                .pickerStyle(.menu).fixedSize()
            }
            caption("Revisão \(revision.number) · \(revision.date.formatted(date: .abbreviated, time: .shortened))")
            if !revision.isValid { section("O que falta", revision.issues.map(\.message)) }
            FlowLayout(spacing: Size.space2) {
                Button("Copiar especificação") { model.copySpecification(revision, in: projection.id) }
                    .buttonStyle(WSButtonStyle(variant: .secondary))
                if model.canPublishRefinement(projection.id) {
                    Button("Atualizar card original") { Task { await model.openRefinementPublishing(projection.id) } }
                        .buttonStyle(WSButtonStyle(variant: .secondary))
                }
            }
            RefinementSpecification(sessionID: projection.id, messageID: revision.messageID).id(revision.messageID)
        } else {
            Text("A especificação aparece aqui quando o agente a entregar.").type(Typo.body).foregroundStyle(Palette.textSecondary)
        }
    }

    private func section(_ title: String, _ items: [String]) -> some View {
        VStack(alignment: .leading, spacing: Size.space1) {
            Text(title).type(Typo.caption).foregroundStyle(Palette.textSecondary).accessibilityAddTraits(.isHeader)
            ForEach(Array(items.enumerated()), id: \.offset) { Text("• \($1)").type(Typo.body).textSelection(.enabled) }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func caption(_ text: String) -> some View {
        Text(text).type(Typo.caption).foregroundStyle(Palette.textSecondary)
    }
}

/// Texto de uma revisão, buscado uma vez ao abrir: a mensagem do plano não muda depois de recebida.
private struct RefinementSpecification: View {
    @Environment(AppModel.self) private var model
    let sessionID: SessionID
    let messageID: UUID
    @State private var text: String?

    var body: some View {
        Group {
            if let text { RemoteMarkdown(text: text, empty: "A especificação está vazia.") }
        }
        .task { text = model.sessions.session(sessionID)?.messages.last { $0.id == messageID }?.text ?? "" }
    }
}
