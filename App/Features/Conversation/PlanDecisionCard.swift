import Application
import Domain
import SwiftUI

/// Plano proposto à espera da decisão do usuário. O texto do plano é a mensagem do agente na conversa.
struct PlanDecisionCard: View {
    @Environment(AppModel.self) private var model
    let projection: SessionProjection

    var body: some View {
        let _ = BodyCounter.hit("PlanDecisionCard")
        let session = projection.info
        let modes = model.sessions.supportedPermissionModes(session.selection.account)
        let permission = modes.contains(session.permissionMode) ? session.permissionMode : .supervised
        VStack(alignment: .leading, spacing: Size.space3) {
            Label(UIText(.conversationPlanReady), systemImage: "list.bullet.clipboard.fill")
                .type(Typo.bodyEmphasis).foregroundStyle(Palette.input)
            Text(UIText { [label = permission.label] text in .conversationImplementExplanation(label: text(label)) })
                .type(Typo.body).foregroundStyle(Palette.text)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Size.space2) {
                Button(UIText(.conversationImplement)) { _ = model.sessions.implementPlan(session.id) }
                    .buttonStyle(WSButtonStyle(variant: .primary))
                    // O plano chega um instante antes de o turno se encerrar, e até lá o pedido seria recusado.
                    .disabled(projection.isRunning || !model.sessions.acceptsTurns(session.selection.account))
                Button(UIText(.conversationKeepPlanning)) { model.continuePlanning(session.id) }
                    .buttonStyle(WSButtonStyle(variant: .secondary))
                    .help(UIText(.conversationKeepPlanningHint))
            }
        }
        .padding(Size.space4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Size.radiusCard).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: Size.radiusCard).strokeBorder(Palette.separator))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("plan-decision")
    }
}
