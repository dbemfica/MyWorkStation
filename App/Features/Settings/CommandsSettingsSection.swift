import SwiftUI
import Domain
import Application

/// Configurações → Comandos: os comandos de barra do app e os criados pela pessoa.
struct CommandsSettingsSection: View {
    @Environment(AppModel.self) private var model
    let padding: CGFloat
    @State private var removing: CustomCommand?

    var body: some View {
        let commands = model.preferences.customCommands
        SettingsPage(title: UIText(.commandsTitle), subtitle: UIText(.commandsSubtitle), padding: padding) {
            Button(UIText(.commandsNew), systemImage: "plus") { model.workspaceSheet = .customCommand(nil) }
                .buttonStyle(WSButtonStyle(variant: .primary))
                .accessibilityIdentifier("new-command")
        } content: {
            if commands.isEmpty {
                VStack(alignment: .leading, spacing: Size.space2) {
                    Text(UIText(.commandsCustom)).type(Typo.bodyEmphasis).foregroundStyle(Palette.text).accessibilityAddTraits(.isHeader)
                    EmptyState(message: UIText(.commandsEmpty), detail: UIText(.commandsEmptyDetail))
                }
            } else {
                SettingsGroup(title: UIText(.commandsCustom), note: UIText(.commandsCustomNote)) {
                    ForEach(commands) { command in
                        CommandRow(command: command, issue: model.commandIssue(command), onRemove: { removing = command })
                    }
                }
            }
            SettingsGroup(title: UIText(.commandsDefault), note: UIText(.commandsDefaultNote)) {
                ForEach(AppCommand.allCases, id: \.self) { command in
                    SettingsRow(title: .verbatim("/\(command.rawValue)"), detail: UIText(command.detail)) {}
                }
            }
        }
        .modifier(CommandRemovalDialog(command: $removing))
    }
}

private struct CommandRow: View {
    @Environment(AppModel.self) private var model
    let command: CustomCommand
    let issue: CustomCommandIssue?
    let onRemove: @MainActor () -> Void

    private var steps: UIText? {
        guard !(command.before + command.after).isEmpty else { return nil }
        return .joined([command.before.isEmpty ? nil : UIText(.commandsBeforeCount(count: command.before.count)),
                        command.after.isEmpty ? nil : UIText(.commandsAfterCount(count: command.after.count))])
    }

    var body: some View {
        HStack(spacing: Size.space3) {
            VStack(alignment: .leading, spacing: Size.space1) {
                Text(verbatim: "/\(command.name)").type(Typo.body).foregroundStyle(Palette.text).lineLimit(1).truncationMode(.middle)
                Text(verbatim: command.summary).type(Typo.caption).foregroundStyle(Palette.textSecondary).lineLimit(1)
                if let steps { Text(steps).type(Typo.caption).foregroundStyle(Palette.textSecondary) }
                if let issue {
                    Label(UIText(issue.message), systemImage: "exclamationmark.triangle.fill")
                        .type(Typo.caption).foregroundStyle(Palette.error).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            Button(UIText(.settingsEdit)) { model.workspaceSheet = .customCommand(command) }.buttonStyle(WSButtonStyle())
                .accessibilityLabel(UIText(.commandsEditNamed(name: command.name)))
            Button(UIText(.settingsRemove)) { onRemove() }.buttonStyle(WSButtonStyle())
                .accessibilityLabel(UIText(.commandsRemoveNamed(name: command.name)))
        }
        .settingsRowPadding()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("command-row-\(command.name)")
    }
}

/// Confirma a remoção ou, se outro comando usa este como etapa, diz qual precisa mudar antes.
private struct CommandRemovalDialog: ViewModifier {
    @Environment(AppModel.self) private var model
    @Binding var command: CustomCommand?

    private var users: [CustomCommand] {
        command.map { CustomCommandRules.references(to: $0.id, in: model.preferences.customCommands) } ?? []
    }

    func body(content: Content) -> some View {
        let users = users, name = command?.name ?? ""
        content.confirmationDialog(users.isEmpty ? UIText(.commandsRemoveQuestion(name: name)) : UIText(.commandsInUseTitle(name: name)),
                                   isPresented: Binding(get: { command != nil }, set: { if !$0 { command = nil } }), titleVisibility: .visible) {
            if users.isEmpty {
                Button(UIText(.settingsRemove), role: .destructive) {
                    if let command { model.removeCommand(command.id) }
                    command = nil
                }
                Button(UIText(.commonCancel), role: .cancel) { command = nil }
            } else {
                Button(UIText(.commonClose), role: .cancel) { command = nil }
            }
        } message: {
            Text(users.isEmpty ? UIText(.commandsRemoveDetail)
                    : UIText(.commandsInUseDetail(names: users.map { "/\($0.name)" }.joined(separator: "\n"))))
        }
    }
}
