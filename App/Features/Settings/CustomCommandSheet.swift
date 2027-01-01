import SwiftUI
import Domain
import Application

/// Formulário de comando personalizado, o mesmo para criar e editar.
struct CustomCommandSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    private let isNew: Bool
    @State private var draft: CustomCommandDraft
    /// Num formulário novo, um campo ainda vazio só acusa erro depois de editado.
    @State private var touchedName: Bool
    @State private var touchedPrompt: Bool
    @State private var formHeight: CGFloat = 480
    /// Lidas uma vez, ao abrir: os anúncios vêm das conversas, que mudam a cada tecla e a cada trecho da resposta.
    @State private var options = CommandStepOptions(custom: [], app: [], agents: [])

    init(command: CustomCommand?, commands: [CustomCommand]) {
        isNew = command == nil
        _draft = State(initialValue: CustomCommandDraft(command, in: commands))
        _touchedName = State(initialValue: command != nil)
        _touchedPrompt = State(initialValue: command != nil)
    }

    var body: some View {
        let _ = BodyCounter.hit("CustomCommandSheet")
        VStack(alignment: .leading, spacing: Size.space4) {
            Text(isNew ? UIText(.commandsNew) : UIText(.commandsEdit)).type(Typo.sectionTitle).accessibilityAddTraits(.isHeader)
            ScrollView {
                VStack(alignment: .leading, spacing: Size.space4) {
                    nameField
                    promptField
                    StepList(title: UIText(.commandsBefore), note: UIText(.commandsBeforeNote), list: \.before, options: options, draft: $draft)
                    StepList(title: UIText(.commandsAfter), note: UIText(.commandsAfterNote), list: \.after, options: options, draft: $draft)
                }
                .padding(2) // O contorno de foco não é cortado pela rolagem.
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { formHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(formHeight, 500))
            // Fora da rolagem: o motivo de não poder salvar e o aviso ficam sempre à vista.
            if let issue = draft.stepsIssue { IssueText(issue: issue).accessibilityIdentifier("command-steps-issue") }
            Text(UIText(.commandsPrivacyNote)).type(Typo.caption).foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(UIText(.commonCancel)) { dismiss() }.buttonStyle(WSButtonStyle()).keyboardShortcut(.cancelAction)
                Button(UIText(.sessionSave), action: save).buttonStyle(WSButtonStyle(variant: .primary)).disabled(!draft.isValid)
            }
        }
        .padding(Size.space6).frame(width: 560).background(Palette.overlay)
        .onAppear { options = model.commandStepOptions(editing: draft.id) }
        .onChange(of: draft.name) { touchedName = true }
        .onChange(of: draft.prompt) { touchedPrompt = true }
    }

    private var nameField: some View {
        VStack(alignment: .leading, spacing: Size.space1) {
            LabeledField(label: UIText(.commandsName), placeholder: UIText(.commandsNamePlaceholder),
                         identifier: "command-name", text: $draft.name)
            if touchedName, let issue = draft.nameIssue {
                IssueText(issue: issue).accessibilityIdentifier("command-name-issue")
            } else {
                Text(UIText(.commandsNameHelp)).type(Typo.caption).foregroundStyle(Palette.textSecondary)
            }
        }
    }

    private var promptField: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(UIText(.commandsPrompt)).type(Typo.label).foregroundStyle(Palette.textSecondary)
            TextEditor(text: $draft.prompt)
                .font(Typo.body.font)
                .foregroundStyle(Palette.text)
                .scrollContentBackground(.hidden)
                .padding(6)
                .frame(height: 120)
                .background(RoundedRectangle(cornerRadius: Size.radiusControl).fill(Palette.rail))
                .overlay(RoundedRectangle(cornerRadius: Size.radiusControl).strokeBorder(Palette.border.opacity(0.7)))
                .accessibilityLabel(UIText(.commandsPrompt))
                .accessibilityIdentifier("command-prompt")
            if touchedPrompt, let issue = draft.promptIssue {
                IssueText(issue: issue)
            } else {
                Text(UIText(.commandsPromptHelp)).type(Typo.caption).foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func save() {
        if model.save(&draft) { dismiss() }
    }
}

private struct IssueText: View {
    let issue: CustomCommandIssue
    var body: some View {
        Label(UIText(issue.message), systemImage: "exclamationmark.triangle.fill")
            .type(Typo.caption).foregroundStyle(Palette.error).fixedSize(horizontal: false, vertical: true)
    }
}

/// Lista Antes ou Depois: adicionar, completar, reordenar e remover.
private struct StepList: View {
    let title: UIText
    let note: UIText
    let list: WritableKeyPath<CustomCommandDraft, [CommandStep]>
    let options: CommandStepOptions
    @Binding var draft: CustomCommandDraft

    var body: some View {
        let steps = draft[keyPath: list]
        VStack(alignment: .leading, spacing: Size.space2) {
            HStack(alignment: .firstTextBaseline, spacing: Size.space2) {
                Text(title).type(Typo.label).foregroundStyle(Palette.textSecondary).accessibilityAddTraits(.isHeader)
                Text(note).type(Typo.caption).foregroundStyle(Palette.textTertiary)
                Spacer(minLength: 0)
                AddStepMenu(title: title, options: options) { draft.add($0, to: list) }
            }
            if !steps.isEmpty {
                GroupedList {
                    ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                        StepRow(position: index + 1, count: steps.count, step: binding(step),
                                onMove: { draft.move(step.id, by: $0, in: list) }, onRemove: { draft.remove(step.id, from: list) })
                    }
                }
            }
        }
    }

    /// Pelo ID: a linha pode sair da lista com o campo ainda em edição.
    private func binding(_ step: CommandStep) -> Binding<CommandStep> {
        Binding(get: { draft[keyPath: list].first { $0.id == step.id } ?? step },
                set: { new in if let index = draft[keyPath: list].firstIndex(where: { $0.id == step.id }) { draft[keyPath: list][index] = new } })
    }
}

private struct StepRow: View {
    @Environment(AppModel.self) private var model
    let position: Int
    let count: Int
    @Binding var step: CommandStep
    let onMove: (Int) -> Void
    let onRemove: () -> Void

    var body: some View {
        let name = model.commandName(step)
        HStack(spacing: Size.space2) {
            Text(UIText.number(position)).type(Typo.caption).monospacedDigit().foregroundStyle(Palette.textTertiary).frame(width: 18)
            VStack(alignment: .leading, spacing: 0) {
                Text(name.map { .verbatim("/\($0)") } ?? UIText(.commandsMissing)).type(Typo.body)
                    .foregroundStyle(name == nil ? Palette.error : Palette.text).lineLimit(1).truncationMode(.middle)
                Text(model.commandOrigin(step)).type(Typo.caption).foregroundStyle(Palette.textSecondary).lineLimit(1)
            }
            .frame(width: 150, alignment: .leading)
            if step.acceptsArguments {
                TextField(UIText(.commandsArguments), text: $step.arguments)
                    .textFieldStyle(.plain).type(Typo.body)
                    .padding(.horizontal, Size.space2).frame(minHeight: 28)
                    .background(RoundedRectangle(cornerRadius: Size.radiusControl).fill(Palette.rail))
                    .focusRing()
                    .accessibilityLabel(UIText(.commandsArgumentsOf(name: name ?? "")))
            } else {
                Spacer(minLength: 0)
            }
            IconButton(symbol: "arrow.up", label: UIText(.commandsMoveUp(name: name ?? "")), size: 24) { onMove(-1) }.disabled(position == 1)
            IconButton(symbol: "arrow.down", label: UIText(.commandsMoveDown(name: name ?? "")), size: 24) { onMove(1) }.disabled(position == count)
            IconButton(symbol: "xmark", label: UIText(.commandsRemoveStep(name: name ?? "")), size: 24, action: onRemove)
        }
        .padding(.horizontal, Size.space3).padding(.vertical, Size.space2)
    }
}

private struct AddStepMenu: View {
    @Environment(AppModel.self) private var model
    let title: UIText
    let options: CommandStepOptions
    let onAdd: (CommandStep.Source) -> Void

    private var groups: [(title: UIText, options: [CommandStepOption])] {
        let agents = options.agents.map { (title: UIText.verbatim(model.agentShortName($0.provider)), options: $0.options) }
        return ([(title: UIText(.commandsCustom), options: options.custom), (title: UIText(.commandsOriginApp), options: options.app)] + agents)
            .filter { !$0.options.isEmpty }
    }

    var body: some View {
        Menu {
            ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                Section(group.title) {
                    ForEach(group.options) { option in Button(.verbatim("/\(option.name)")) { onAdd(option.source) } }
                }
            }
        } label: {
            Label(UIText(.commandsAddStep), systemImage: "plus")
        }
        .clickableCursor()
        .menuStyle(.button)
        .buttonStyle(WSButtonStyle())
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(UIText { [title] text in .commandsAddStepTo(list: text(title)) })
    }
}
