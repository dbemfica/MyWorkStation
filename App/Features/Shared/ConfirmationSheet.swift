import SwiftUI
import Application

/// Confirmação de operação externa (`dialog` do protótipo): ação, alvo e conta.
struct ConfirmationSheet: View {
    @Environment(AppModel.self) private var model
    let request: OperationRequest

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space4) {
            Text(request.title).type(Typo.sectionTitle)
            Grid(alignment: .leading, horizontalSpacing: Size.space4, verticalSpacing: Size.space2) {
                GridRow {
                    Text(UIText(.commonDestination)).type(Typo.metadata).foregroundStyle(Palette.textSecondary)
                    Text(request.targetText.map { UIText($0) } ?? .verbatim(request.target)).type(Typo.body).textSelection(.enabled)
                }
                if let account = request.account {
                    GridRow {
                        Text(UIText(.commonAccount)).type(Typo.metadata).foregroundStyle(Palette.textSecondary)
                        Text(KnownName.account(account)).type(Typo.body)
                    }
                }
            }
            if let detail = request.detail {
                Text(detail).type(Typo.body).foregroundStyle(Palette.textSecondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button(UIText(.commonCancel)) { model.operations.dismiss() }
                    .buttonStyle(WSButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button(UIText(.commonConfirm)) { Task { await model.runConfirmed() } }
                    .buttonStyle(WSButtonStyle(variant: request.isDestructive ? .destructive : .primary))
                    // Em ações destrutivas, Return não confirma: exige clique ou Espaço no botão.
                    .keyboardShortcut(request.isDestructive ? nil : .defaultAction)
            }
        }
        .padding(Size.space6)
        .frame(width: 440)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(UIText { [title = request.title] text in .commonConfirmOperationTitle(title: text(title)) })
        .background(Palette.overlay)
    }
}
