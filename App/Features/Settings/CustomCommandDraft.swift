import Foundation
import Domain
import Application

/// Rascunho do formulário de comando: erros por campo e a edição das listas de etapas.
struct CustomCommandDraft: Equatable {
    let id: CustomCommandID
    /// Cadastro no momento em que o formulário abriu ou da última tentativa de salvar.
    var commands: [CustomCommand]
    var name: String
    var prompt: String
    var before: [CommandStep]
    var after: [CommandStep]

    init(_ command: CustomCommand?, in commands: [CustomCommand]) {
        id = command?.id ?? CustomCommandID()
        self.commands = commands
        name = command?.name ?? ""
        prompt = command?.prompt ?? ""
        before = command?.before ?? []
        after = command?.after ?? []
    }

    var command: CustomCommand {
        CustomCommand(id: id, name: CustomCommandRules.normalizedName(name), prompt: prompt, before: before, after: after)
    }

    var nameIssue: CustomCommandIssue? { CustomCommandRules.nameIssue(name, editing: id, in: commands, reserved: AppCommand.names) }
    var promptIssue: CustomCommandIssue? { CustomCommandRules.promptIssue(prompt) }
    var stepsIssue: CustomCommandIssue? { CustomCommandRules.stepsIssue(command, in: commands, reserved: AppCommand.names) }
    var isValid: Bool { nameIssue == nil && promptIssue == nil && stepsIssue == nil }

    mutating func add(_ source: CommandStep.Source, to list: WritableKeyPath<CustomCommandDraft, [CommandStep]>) {
        self[keyPath: list].append(CommandStep(source))
    }

    mutating func remove(_ step: UUID, from list: WritableKeyPath<CustomCommandDraft, [CommandStep]>) {
        self[keyPath: list].removeAll { $0.id == step }
    }

    mutating func move(_ step: UUID, by offset: Int, in list: WritableKeyPath<CustomCommandDraft, [CommandStep]>) {
        guard let index = self[keyPath: list].firstIndex(where: { $0.id == step }),
              self[keyPath: list].indices.contains(index + offset) else { return }
        self[keyPath: list].swapAt(index, index + offset)
    }
}

extension CommandStep {
    /// Os comandos do app usados como etapa não recebem complemento.
    var acceptsArguments: Bool {
        if case .app = source { false } else { true }
    }
}
