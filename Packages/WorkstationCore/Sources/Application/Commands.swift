import Foundation
import Domain

/// Palavra sob o cursor que abre um menu no compositor: `/` (comandos, só no início),
/// `$` (citar skill), `:` (inserir o conteúdo do skill), `@` (citar arquivo do projeto) ou `#` (citar issue ou PR do GitHub).
public struct ComposerTrigger: Hashable, Sendable {
    public enum Kind: Hashable, Sendable { case command, skillMention, skillInsert, file, reference }

    public var kind: Kind
    /// Texto digitado depois do sinal.
    public var query: String
    /// Início do gatilho (sinal incluído), em unidades UTF-16 como no `NSTextView`.
    public var location: Int
    public var length: Int

    public init(kind: Kind, query: String, location: Int, length: Int) {
        self.kind = kind
        self.query = query
        self.location = location
        self.length = length
    }

    public static func detect(in text: String, cursor: Int) -> ComposerTrigger? {
        // No modo terminal, `$`, `:`, `@` e `#` pertencem ao comando.
        guard !ShellDraft.mode(of: text).isShell else { return nil }
        let units = Array(text.utf16)
        guard cursor >= 0, cursor <= units.count else { return nil }
        var start = cursor
        while start > 0, !isSpace(units[start - 1]) { start -= 1 }
        guard start < cursor else { return nil }
        let word = String(decoding: units[start..<cursor], as: UTF16.self)
        if let file = fileTrigger(word, at: start) { return file }
        if let reference = referenceTrigger(word, at: start) { return reference }
        guard let sigil = word.first else { return nil }
        let query = String(word.dropFirst())
        guard query.unicodeScalars.allSatisfy(isNameScalar) else { return nil }
        let kind: Kind
        switch sigil {
        case "/" where start == 0: kind = .command
        case "$": kind = .skillMention
        case ":": kind = .skillInsert
        default: return nil
        }
        return ComposerTrigger(kind: kind, query: query, location: start, length: cursor - start)
    }

    /// `@caminho` no início da palavra ou depois de `(`. `@arquivo:12` já indica a linha, e `@"` já está entre aspas.
    private static func fileTrigger(_ word: String, at start: Int) -> ComposerTrigger? {
        let offset = word.hasPrefix("(") ? 1 : 0
        let mention = word.dropFirst(offset)
        guard mention.first == "@" else { return nil }
        let query = String(mention.dropFirst())
        guard !query.contains("\""), !query.contains("@"), query.range(of: #":\d"#, options: .regularExpression) == nil else { return nil }
        return ComposerTrigger(kind: .file, query: query, location: start + offset, length: mention.utf16.count)
    }

    /// `#231`, `#login` ou `#issue/231`, no início da palavra ou depois de `(`.
    private static func referenceTrigger(_ word: String, at start: Int) -> ComposerTrigger? {
        let offset = word.hasPrefix("(") ? 1 : 0
        let mention = word.dropFirst(offset)
        guard mention.first == "#" else { return nil }
        let query = String(mention.dropFirst())
        guard query.unicodeScalars.allSatisfy({ $0 == "/" || ($0 != ":" && isNameScalar($0)) }) else { return nil }
        return ComposerTrigger(kind: .reference, query: query, location: start + offset, length: mention.utf16.count)
    }

    /// Troca o gatilho pelo texto escolhido e devolve o novo texto e a posição do cursor.
    public func apply(_ insertion: String, to text: String) -> (text: String, cursor: Int) {
        var units = Array(text.utf16)
        let end = min(location + length, units.count)
        var inserted = Array(insertion.utf16)
        var skip = 0
        // Evita espaço duplo quando já existe um espaço logo depois do gatilho.
        if inserted.last == 32, end < units.count, Self.isSpace(units[end]) {
            inserted.removeLast()
            skip = 1
        }
        units.replaceSubrange(location..<end, with: inserted)
        return (String(decoding: units, as: UTF16.self), location + inserted.count + skip)
    }

    private static func isSpace(_ unit: UInt16) -> Bool { unit == 32 || unit == 10 || unit == 9 || unit == 13 }

    static func isNameScalar(_ s: Unicode.Scalar) -> Bool {
        CharacterSet.alphanumerics.contains(s) || "-_.:".unicodeScalars.contains(s)
    }
}

/// Subcomandos de `/goal`.
public enum GoalCommand: Hashable, Sendable {
    case show, set(String), clear, pause, resume
}

/// Formas de `/plan`.
public enum PlanCommand: Hashable, Sendable {
    case toggle, off
    /// Liga o modo e envia o pedido.
    case request(String)
}

/// Comandos de barra que o app trata; os demais vão ao provedor como texto.
public enum AppCommand: String, CaseIterable, Hashable, Sendable {
    case model, clear, compact, context, fork, goal, restart, plan

    /// Nomes que um comando personalizado não pode usar.
    public static let names = allCases.map(\.rawValue)
    /// Os que podem ser etapa de um comando personalizado. Os outros abrem interface, mudam de conversa ou controlam a sessão.
    public static let sequenceSteps: [AppCommand] = [.clear, .compact, .context, .restart]

    public var detail: AppText {
        switch self {
        case .model: AppText("core.chooseAgentAndModel", "Escolher agente e modelo")
        case .clear: AppText("core.startANewAgentSessionIn", "Começar uma sessão nova do agente nesta conversa")
        case .compact: AppText("core.compactTheConversationContext", "Compactar o contexto da conversa")
        case .context: AppText("core.showContextWindowUsage", "Mostrar o uso da janela de contexto")
        case .fork: AppText("core.openACopyOfThisConversation", "Abrir uma cópia desta conversa até a última resposta")
        case .goal: AppText("core.setAGoalTheAgentKeeps", "Definir um objetivo: o agente continua até cumprir")
        case .restart: AppText("core.restartTheAgentSessionToLoad", "Reiniciar a sessão do agente para carregar skills e MCP novos")
        case .plan: AppText("core.planBeforeMakingChangesTheAgent", "Planejar antes de alterar: o agente propõe e você aprova")
        }
    }
}

public enum SlashCommand: Hashable, Sendable {
    case model, clear, compact, context, fork, restart
    case goal(GoalCommand)
    case plan(PlanCommand)
    /// Comando do provedor (ex.: `/review`), enviado ao agente como texto.
    case provider(name: String, arguments: String)

    /// `nil` quando o texto não começa com um comando (`/Users/…` e `// …` não são comandos).
    public static func parse(_ text: String) -> SlashCommand? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/") else { return nil }
        let body = trimmed.dropFirst()
        let nameEnd = body.firstIndex(where: { $0.isWhitespace }) ?? body.endIndex
        let name = String(body[..<nameEnd])
        guard let first = name.unicodeScalars.first, CharacterSet.alphanumerics.contains(first),
              name.unicodeScalars.allSatisfy(ComposerTrigger.isNameScalar) else { return nil }
        let arguments = body[nameEnd...].trimmingCharacters(in: .whitespacesAndNewlines)
        switch AppCommand(rawValue: name.lowercased()) {
        case .model: return .model
        case .clear: return .clear
        case .compact: return .compact
        case .context: return .context
        case .fork: return .fork
        case .restart: return .restart
        case .goal:
            switch arguments.lowercased() {
            case "": return .goal(.show)
            case "clear": return .goal(.clear)
            case "pause": return .goal(.pause)
            case "resume": return .goal(.resume)
            default: return .goal(.set(arguments))
            }
        case .plan:
            switch arguments.lowercased() {
            case "": return .plan(.toggle)
            case "off": return .plan(.off)
            default: return .plan(.request(arguments))
            }
        case nil: return .provider(name: name, arguments: arguments)
        }
    }

    public var appCommand: AppCommand? {
        switch self {
        case .model: .model
        case .clear: .clear
        case .compact: .compact
        case .context: .context
        case .fork: .fork
        case .restart: .restart
        case .goal: .goal
        case .plan: .plan
        case .provider: nil
        }
    }
}

/// Item do menu `/`.
public struct CommandSuggestion: Hashable, Sendable, Identifiable {
    public enum Source: Hashable, Sendable { case app, custom, provider }
    public var id: String { name }
    public var name: String
    public var detail: AppText
    public var source: Source

    public init(name: String, detail: AppText, source: Source) {
        self.name = name
        self.detail = detail
        self.source = source
    }
}

/// Como citar um skill no texto, conforme o agente.
public enum SkillMentionStyle: Hashable, Sendable {
    /// Codex: `$nome` em qualquer ponto do texto.
    case dollar
    /// Claude Code: `/nome` no início da mensagem.
    case slash
}

public enum SkillInsertion {
    public static func mention(_ name: String, style: SkillMentionStyle, atStart: Bool) -> String {
        switch style {
        case .dollar: "$\(name) "
        case .slash: atStart ? "/\(name) " : "skill \(name) "
        }
    }
}

public enum CommandCatalog {
    /// Comandos do app (os aceitos pelo agente), personalizados e do provedor, filtrados pela busca. Um nome repetido fica com o primeiro.
    public static func commands(query: String, custom: [CustomCommand] = [], providerCommands: [String],
                                supports: (AppCommand) -> Bool = { _ in true }) -> [CommandSuggestion] {
        let app = AppCommand.allCases.filter(supports).map { CommandSuggestion(name: $0.rawValue, detail: $0.detail, source: .app) }
        let personal = custom.filter { !CustomCommandRules.isReserved($0.name, AppCommand.names) }
            .map { CommandSuggestion(name: $0.name, detail: .verbatim($0.summary), source: .custom) }
        let reserved = Set(AppCommand.names + personal.map { CustomCommandRules.key($0.name) })
        var seen = Set<String>()
        let provider = providerCommands.filter { !reserved.contains(CustomCommandRules.key($0)) && seen.insert($0).inserted }
            .map { CommandSuggestion(name: $0, detail: AppText("core.agentCommand", "Comando do agente"), source: .provider) }
        return rank(app + personal + provider, query: query, name: \.name)
    }

    /// Skills em disco e os anunciados só pelo agente, sem os ocultos.
    public static func skills(query: String, skills: [SkillInfo], hidden: Set<String> = [],
                              providerSkills: [String] = []) -> [SkillInfo] {
        var seen = Set<String>()
        var all = skills.filter { seen.insert($0.name).inserted }
        all += providerSkills.filter { seen.insert($0).inserted }
            .map { SkillInfo(name: $0, description: "", path: "", source: "Agente") }
        return rank(all.filter { !hidden.contains($0.name) }, query: query, name: \.name)
    }

    /// Começo do nome primeiro, depois qualquer trecho; mantém a ordem original em cada grupo.
    static func rank<T>(_ items: [T], query: String, name: KeyPath<T, String>) -> [T] {
        let q = query.lowercased()
        guard !q.isEmpty else { return items }
        let prefix = items.filter { $0[keyPath: name].lowercased().hasPrefix(q) }
        let contains = items.filter { let n = $0[keyPath: name].lowercased(); return !n.hasPrefix(q) && n.contains(q) }
        return prefix + contains
    }
}

/// Pedido de interface que um comando faz ao app.
public enum CommandUIAction: Hashable, Sendable {
    case openModelPicker
    /// Sair do planejamento encerra o refinamento: a tela confirma antes.
    case confirmRefinementCancel
}
