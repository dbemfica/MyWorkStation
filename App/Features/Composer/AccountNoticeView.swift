import SwiftUI
import Domain
import Application

/// Aviso acima do compositor quando a conta da conversa foi removida, expirou ou mudou de login.
struct AccountNoticeView: View {
    @Environment(AppModel.self) private var model
    let session: AgentSession

    var body: some View {
        if let notice = model.accountNotice(for: session) {
            let ref = session.selection.account
            let others = model.otherAccounts(for: session)
            VStack(alignment: .leading, spacing: Size.space3) {
                VStack(alignment: .leading, spacing: Size.space1) {
                    Label(notice.title, systemImage: "person.crop.circle.badge.exclamationmark").type(Typo.bodyEmphasis)
                        .foregroundStyle(Palette.warning)
                    Text(notice.detail).type(Typo.metadata).foregroundStyle(Palette.text).fixedSize(horizontal: false, vertical: true)
                }
                FlowLayout(spacing: Size.space2) {
                    Button(notice.actionLabel) { Task { await run(notice.action, ref) } }
                        .buttonStyle(WSButtonStyle(variant: .primary))
                        .disabled(model.accounts.isBusy(ref))
                    ForEach(others) { account in
                        Button(UIText { [name = model.accounts.nameText(of: account.ref)] text in .composerNewConversationWithAccount(name: text(UIText(name))) }) { model.startConversation(from: session.id, with: account.ref) }
                            .buttonStyle(WSButtonStyle())
                    }
                    if model.accounts.isBusy(ref) { ProgressView().controlSize(.small).accessibilityLabel(UIText(.composerConnecting)) }
                }
            }
            .padding(Size.space3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Size.radiusSurface).fill(Tone.warning.surface))
            .padding(.bottom, Size.space2)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("account-notice")
        }
    }

    private func run(_ action: AccountNotice.Action, _ ref: AgentAccountRef) async {
        switch action {
        case .confirmIdentity: model.accounts.confirmIdentity(ref)
        case .relink: await model.relinkAccount(ref)
        case .reconnect: await model.runAccount(model.accounts.state(ref).isEstablished ? .reconnect : .connect, on: ref)
        }
    }
}
