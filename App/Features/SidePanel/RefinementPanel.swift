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
                    if !refinement.limits.notices.isEmpty { section(UIText(.refinementReadingLimits), refinement.limits.notices.map { UIText($0) }) }
                    if !refinement.dismissedQuestions.isEmpty { section(UIText(.refinementDismissedQuestions), refinement.dismissedQuestions.map(UIText.verbatim)) }
                    RefinementChanges(changes: refinement.changes)
                    revisions(refinement)
                } else {
                    EmptyState(message: UIText(.refinementNone), detail: UIText(.refinementNoneHint))
                }
            }
            .padding(Size.space4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(UIText(.refinementName))
        .accessibilityIdentifier("refinement-panel")
    }

    private func header(_ refinement: RequirementRefinement) -> some View {
        VStack(alignment: .leading, spacing: Size.space1) {
            Text(RefinementText.title(refinement.phase, replyIsQuestion: refinement.replyIsQuestion)).type(Typo.bodyEmphasis)
                .accessibilityAddTraits(.isHeader)
            RefinementCardLink(card: refinement.card)
            if let approval = refinement.approval {
                caption(UIText { [revision = "\(approval.revision)", date = UIText.dateTime(approval.date)] text in .refinementRevisionApproved(revision: revision, date: text(date)) })
            }
            if let publication = refinement.publication {
                caption(UIText { [revision = "\(publication.revision)", date = UIText.dateTime(publication.date)] text in .refinementRevisionSaved(revision: revision, date: text(date)) })
            }
        }
    }

    @ViewBuilder private func revisions(_ refinement: RequirementRefinement) -> some View {
        if let revision = refinement.revisions.first(where: { $0.number == chosen }) ?? refinement.latestRevision {
            if refinement.revisions.count > 1 {
                Picker(UIText(.refinementRevision), selection: Binding(get: { revision.number }, set: { chosen = $0 == refinement.latestRevision?.number ? nil : $0 })) {
                    ForEach(refinement.revisions.reversed()) { Text(UIText(.refinementRevisionNumber(number: "\($0.number)"))).tag($0.number) }
                }
                .clickableCursor()
                .pickerStyle(.menu).fixedSize()
            }
            caption(UIText { [number = "\(revision.number)", date = UIText.dateTime(revision.date)] text in .refinementRevisionDate(number: number, date: text(date)) })
            if !revision.isValid { section(UIText(.refinementMissing), revision.issues.map { UIText($0.message) }) }
            FlowLayout(spacing: Size.space2) {
                Button(UIText(.refinementCopySpecification)) { model.copySpecification(revision, in: projection.id) }
                    .buttonStyle(WSButtonStyle(variant: .secondary))
                if model.canPublishRefinement(projection.id) {
                    Button(UIText(.refinementUpdateCard)) { Task { await model.openRefinementPublishing(projection.id) } }
                        .buttonStyle(WSButtonStyle(variant: .secondary))
                }
            }
            RefinementSpecification(sessionID: projection.id, messageID: revision.messageID).id(revision.messageID)
        } else {
            Text(UIText(.refinementSpecificationPlaceholder)).type(Typo.body).foregroundStyle(Palette.textSecondary)
        }
    }

    private func section(_ title: UIText, _ items: [UIText]) -> some View {
        VStack(alignment: .leading, spacing: Size.space1) {
            Text(title).type(Typo.caption).foregroundStyle(Palette.textSecondary).accessibilityAddTraits(.isHeader)
            ForEach(Array(items.enumerated()), id: \.offset) { Text(UIText.joined([.verbatim("•"), $1], separator: " ")).type(Typo.body).textSelection(.enabled) }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func caption(_ text: UIText) -> some View {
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
            if let text { RemoteMarkdown(text: text, empty: UIText(.refinementSpecificationEmpty)) }
        }
        .task { text = model.sessions.session(sessionID)?.messages.last { $0.id == messageID }?.text ?? "" }
    }
}
