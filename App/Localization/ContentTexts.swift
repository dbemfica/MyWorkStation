import Foundation
import Domain
import Application

/// Nomes que o app dá a conteúdos. O texto salvo continua em português, porque também vai ao agente; aqui só muda o
/// que aparece na tela. O prefixo é reconhecido apenas nos itens que o próprio app cria.
private enum AppNamed {
    static func text(_ name: String, prefix: String, _ shown: @escaping @Sendable (String) -> LocalizedStringResource) -> UIText? {
        guard name.hasPrefix(prefix) else { return nil }
        return UIText(shown(String(name.dropFirst(prefix.count))))
    }
}

extension ContextItem {
    var titleText: UIText {
        guard source == nil else { return .verbatim(title) }
        let shown: UIText? = switch kind {
        case .quote: AppNamed.text(title, prefix: "Citação: ") { .contentQuoteTitle(text: $0) }
        case .note: AppNamed.text(title, prefix: "Comando: ") { .contentCommandTitle(text: $0) }
            ?? AppNamed.text(title, prefix: "Janela: ") { .contentWindowTitle(text: $0) }
            ?? AppNamed.text(title, prefix: "Elemento: ") { .contentElementTitle(text: $0) }
        default: nil
        }
        return shown ?? .verbatim(title)
    }
}

extension Attachment {
    var nameText: UIText {
        if kind == .image {
            return name == "Imagem colada" ? UIText(.sessionPastedImage) : AppNamed.text(name, prefix: "Página ") { .contentPageTitle(text: $0) } ?? .verbatim(name)
        }
        guard path == nil else { return .verbatim(name) }
        return AppNamed.text(name, prefix: "Texto colado: ") { .contentPastedText(text: $0) } ?? .verbatim(name)
    }
}

extension ActivityItem {
    /// Comando, busca ou ferramenta como o agente informou; sem nome, o do app no idioma da interface.
    var shownTitle: UIText { titleText.map { UIText($0) } ?? .verbatim(title) }
}

extension SubagentInfo {
    /// "Subagente" é o nome que os adaptadores usam quando o agente não informa um.
    var titleText: UIText { title == "Subagente" ? UIText(.activitySubagent) : .verbatim(title) }
}

extension BackgroundTask {
    var titleText: UIText {
        switch title {
        case "Comando em segundo plano": UIText(.activityBackgroundCommand)
        case "Tarefa em segundo plano": UIText(.activityBackgroundTask)
        default: .verbatim(title)
        }
    }
}

// Situações e nomes que os adaptadores preenchem quando o serviço não informa um.

extension DashboardItem {
    var statusText: UIText? {
        switch status {
        case nil: nil
        case "Rascunho"?: UIText(.dashboardDraft)
        case "Aprovado"?: UIText(.dashboardApproved)
        case "Mudanças pedidas"?: UIText(.dashboardChangesRequested)
        case let other?: .verbatim(other)
        }
    }
}

extension DashboardCommit {
    var titleText: UIText { title == "Sem mensagem" ? UIText(.dashboardCommitWithoutMessage) : .verbatim(title) }
}

extension Conversation {
    var titleText: UIText {
        switch (kind, title) {
        case (.chat, "Reunião"): UIText(.teamsMeeting)
        case (.channel, "Canal"): UIText(.teamsChannel)
        default: .verbatim(title)
        }
    }
    var detailText: UIText? {
        detail.map { kind == .channel && $0 == "Equipe" ? UIText(.teamsTeam) : .verbatim($0) }
    }
}

extension TeamsMessage {
    var authorText: UIText { author == "Desconhecido" ? UIText(.teamsUnknownAuthor) : .verbatim(author) }
}

/// Nomes fixos que os conectores usam quando o agente ou o serviço não informa um. Só o valor exato é reconhecido.
enum KnownName {
    static func model(_ name: String) -> UIText {
        switch name {
        case "Padrão da CLI": UIText(.contentDefaultCLIModel)
        case "Padrão do Copilot": UIText(.contentDefaultCopilotModel)
        default: .verbatim(name)
        }
    }

    static func account(_ name: String) -> UIText {
        switch name {
        case "Conta claude.ai": UIText(.contentClaudeAccount)
        case "Conta ChatGPT": UIText(.contentChatGPTAccount)
        case "Conta Microsoft": UIText(.contentMicrosoftAccount)
        default: .verbatim(name)
        }
    }

    static func scope(_ name: String) -> UIText {
        switch name {
        case "usuário": UIText(.contentUserScope)
        case "projeto": UIText(.contentProjectScope)
        default: .verbatim(name)
        }
    }

    /// Resposta de sim ou não que o app oferece quando o formulário do agente só traz o campo.
    static func option(_ option: UserQuestion.Option) -> UIText {
        switch (option.id, option.label) {
        case ("true", "Sim"): UIText(.questionYes)
        case ("false", "Não"): UIText(.questionNo)
        default: .verbatim(option.label)
        }
    }

    /// Falhas que o conector escreve no lugar da saída da ação.
    static func output(_ text: String) -> UIText {
        switch text {
        case "Limite de uso da geração de imagens atingido.": UIText(.activityImageLimit)
        case "Não foi possível gerar a imagem.": UIText(.activityImageFailed)
        default: .verbatim(text)
        }
    }

    static func permission(_ description: String) -> UIText {
        let review = "revisão automática"
        if description == review { return UIText(.contentAutoReview) }
        guard description.hasSuffix(" · " + review) else { return .verbatim(description) }
        return UIText(.contentWithAutoReview(permission: String(description.dropLast(review.count + 3))))
    }
}

extension SkillInfo {
    var sourceText: UIText {
        if source == "Agente" { return UIText(.contentAgentSource) }
        for (suffix, shown) in [(" · usuário", { LocalizedStringResource.contentPlaceUser(name: $0) }),
                                (" · projeto", { LocalizedStringResource.contentPlaceProject(name: $0) })] as [(String, (String) -> LocalizedStringResource)]
        where source.hasSuffix(suffix) {
            return UIText(shown(String(source.dropLast(suffix.count))))
        }
        return .verbatim(source)
    }
}
