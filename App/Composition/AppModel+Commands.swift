import Foundation
import Domain
import Application

/// Comando que pode virar etapa de outro.
struct CommandStepOption: Identifiable, Hashable {
    var source: CommandStep.Source
    var name: String
    var id: CommandStep.Source { source }
}

struct CommandStepOptions: Hashable {
    struct AgentGroup: Identifiable, Hashable {
        var provider: ConnectorID
        var options: [CommandStepOption]
        var id: ConnectorID { provider }
    }
    var custom: [CommandStepOption]
    var app: [CommandStepOption]
    var agents: [AgentGroup]
}

/// Cadastro dos comandos personalizados. Vale na hora para todas as conversas.
extension AppModel {
    /// Cria ou atualiza. Devolve `false`, sem salvar, quando o cadastro tem algum erro.
    @discardableResult
    func saveCommand(_ command: CustomCommand) -> Bool {
        let commands = preferences.customCommands
        guard CustomCommandDraft(command, in: commands).isValid else { return false }
        updatePreferences { preferences in
            if let index = preferences.customCommands.firstIndex(where: { $0.id == command.id }) {
                preferences.customCommands[index] = command
            } else {
                preferences.customCommands.append(command)
            }
        }
        return true
    }

    /// Salva o formulário. Se o cadastro mudou desde a abertura e agora há um erro, o rascunho passa a mostrá-lo.
    func save(_ draft: inout CustomCommandDraft) -> Bool {
        if saveCommand(draft.command) { return true }
        draft.commands = preferences.customCommands
        return false
    }

    /// Um comando usado como etapa só sai depois que as referências saírem.
    @discardableResult
    func removeCommand(_ id: CustomCommandID) -> Bool {
        guard CustomCommandRules.references(to: id, in: preferences.customCommands).isEmpty else { return false }
        updatePreferences { $0.customCommands.removeAll { $0.id == id } }
        return true
    }

    /// Problema de um comando já salvo, como um nome que o app passou a usar.
    func commandIssue(_ command: CustomCommand) -> CustomCommandIssue? {
        let draft = CustomCommandDraft(command, in: preferences.customCommands)
        return draft.nameIssue ?? draft.promptIssue ?? draft.stepsIssue
    }

    func commandStepOptions(editing id: CustomCommandID) -> CommandStepOptions {
        let custom = preferences.customCommands
        let agents = sessions.announcedCommands().map { provider, names in
            CommandStepOptions.AgentGroup(provider: provider, options: CommandCatalog.commands(query: "", custom: custom, providerCommands: names)
                .filter { $0.source == .provider }.map { CommandStepOption(source: .agent(provider, $0.name), name: $0.name) })
        }
        return CommandStepOptions(
            custom: custom.filter { $0.id != id }.map { CommandStepOption(source: .custom($0.id), name: $0.name) },
            app: AppCommand.sequenceSteps.map { CommandStepOption(source: .app($0.rawValue), name: $0.rawValue) },
            agents: agents.filter { !$0.options.isEmpty }.sorted { agentShortName($0.provider) < agentShortName($1.provider) }
        )
    }

    /// Nome da etapa; `nil` quando o comando personalizado não existe mais.
    func commandName(_ step: CommandStep) -> String? {
        switch step.source {
        case .custom(let id): preferences.customCommands.first { $0.id == id }?.name
        case .app(let name), .agent(_, let name): name
        }
    }

    func commandOrigin(_ step: CommandStep) -> UIText {
        switch step.source {
        case .custom: UIText(.commandsOriginCustom)
        case .app: UIText(.commandsOriginApp)
        case .agent(let provider, _): .verbatim(agentShortName(provider))
        }
    }
}
