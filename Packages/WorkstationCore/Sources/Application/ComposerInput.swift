import Foundation
import Domain

/// Regras de teclado do compositor: Enter envia (⌘ + Enter também), Shift + Enter insere linha,
/// composição por método de entrada (IME) nunca dispara envio.
public enum ComposerInput {
    public enum Action: Equatable, Sendable { case send, insertNewline, passThrough, ignore }

    public static func resolveReturn(command: Bool = false, shift: Bool = false, hasMarkedText: Bool, canSend: Bool) -> Action {
        if hasMarkedText { return .passThrough }
        if shift && !command { return .insertNewline }
        return canSend ? .send : .ignore
    }
}

/// Texto de ajuda do compositor vazio.
public enum ComposerPlaceholder {
    public static func text(suggestion: String?, hasFolder: Bool, hasGitHub: Bool = false, hasAzure: Bool = false) -> AppText {
        if let suggestion { return AppText("composer.suggestion", "\(suggestion)   (Tab para usar)", suggestion) }
        let sources: AppText? = switch (hasGitHub, hasAzure) {
        case (true, true): AppText("composer.bothSources", "# GitHub e Azure,")
        case (true, false): .verbatim("# GitHub,")
        case (false, true): .verbatim("# Azure,")
        case (false, false): nil
        }
        return .joined([AppText("composer.askAnything", "Peça qualquer coisa."),
                        hasFolder ? AppText("composer.filesHint", "@ arquivos,") : nil,
                        sources,
                        AppText("composer.shortcutsHint", "$ skills, / comandos, ! terminal")])
    }
}

/// O que Enter faz com o rascunho.
public enum DraftMode: Hashable, Sendable {
    /// Mensagem ou comando de barra para o agente.
    case message
    /// Comando do terminal; `canRun` é falso enquanto só há o `!`.
    case shell(canRun: Bool)

    public var isShell: Bool { self != .message }
}

/// `!` como primeiro caractere do rascunho: o resto é um comando do terminal.
public enum ShellDraft {
    public static let sigil: Character = "!"

    public static func mode(of draft: String) -> DraftMode {
        guard draft.first == sigil else { return .message }
        return .shell(canRun: draft.dropFirst().contains { !$0.isWhitespace })
    }

    public static func command(in draft: String) -> String? {
        guard mode(of: draft) == .shell(canRun: true) else { return nil }
        return draft.dropFirst().trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Como um arquivo do projeto é citado no texto da mensagem.
public enum FileMention {
    public static func text(_ path: String) -> String {
        path.contains(where: \.isWhitespace) ? "@\"\(path)\" " : "@\(path) "
    }
}

/// Como uma issue, um pull request ou um card é citado no texto da mensagem.
public enum ReferenceMention {
    /// O Azure usa `AB#` para cards e `!` para pull requests, o que evita confusão com um número do GitHub.
    /// Fora do repositório da pasta, o número sozinho apontaria para outro item.
    public static func text(_ item: RepositoryReference, isSessionRepository: Bool) -> String {
        if item.kind == .workItem { return "AB#\(item.number) " }
        if item.source != RepositoryReference.gitHub { return "\(item.repository)!\(item.number) " }
        return (isSessionRepository ? "" : item.repository) + "#\(item.number) "
    }
}
