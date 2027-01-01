import Foundation

/// Identificador estável de um comando personalizado: renomear não quebra as etapas que o usam.
public struct CustomCommandID: Hashable, Sendable, Codable {
    public let rawValue: UUID
    public init(_ rawValue: UUID = UUID()) { self.rawValue = rawValue }
}

/// Etapa que roda antes ou depois de um comando personalizado.
public struct CommandStep: Hashable, Sendable, Codable, Identifiable {
    public enum Source: Hashable, Sendable, Codable {
        case custom(CustomCommandID)
        /// Comando padrão do app, pelo nome.
        case app(String)
        /// Comando anunciado por um agente.
        case agent(ConnectorID, String)
    }

    public var id: UUID
    public var source: Source
    /// Complemento fixo desta etapa.
    public var arguments: String

    public init(_ source: Source, arguments: String = "", id: UUID = UUID()) {
        self.id = id
        self.source = source
        self.arguments = arguments
    }
}

/// Comando de barra criado pela pessoa. Vale para todas as conversas, agentes e contas.
public struct CustomCommand: Hashable, Sendable, Codable, Identifiable {
    public var id: CustomCommandID
    /// Sem a barra.
    public var name: String
    public var prompt: String
    public var before: [CommandStep]
    public var after: [CommandStep]

    public init(id: CustomCommandID = CustomCommandID(), name: String, prompt: String, before: [CommandStep] = [], after: [CommandStep] = []) {
        self.id = id
        self.name = name
        self.prompt = prompt
        self.before = before
        self.after = after
    }

    /// Primeira linha com texto, para as listas.
    public var summary: String {
        prompt.split(whereSeparator: \.isNewline).lazy.map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? ""
    }
}

public enum CustomCommandIssue: Error, Hashable, Sendable {
    case emptyName, invalidName, longName, emptyPrompt, missingStep, tooManySteps
    case reservedName(String), repeatedName(String)
    /// Nomes na ordem em que se chamam; o último fecha o ciclo.
    case cycle([String])

    public var message: AppText {
        switch self {
        case .emptyName: AppText("commands.emptyName", "Informe o nome do comando.")
        case .invalidName: AppText("commands.invalidName", "Comece com letra ou número e use só letras, números, hífen e sublinhado.")
        case .longName: AppText("commands.longName", "Use no máximo 64 caracteres.")
        case .emptyPrompt: AppText("commands.emptyPrompt", "Escreva o prompt do comando.")
        case .missingStep: AppText("commands.missingStep", "Uma das etapas usa um comando que não existe mais.")
        case .tooManySteps: AppText("commands.tooManySteps", "Com os comandos aninhados, a sequência passa de 50 etapas.")
        case .reservedName(let name): AppText("commands.reservedName", "/\(name) é um comando do app. Escolha outro nome.", name)
        case .repeatedName(let name): AppText("commands.repeatedName", "Já existe um comando /\(name).", name)
        case .cycle(let names):
            AppText("commands.cycle", "As etapas formam um ciclo: \(Self.path(names)).", Self.path(names))
        }
    }

    private static func path(_ names: [String]) -> String { names.map { "/" + $0 }.joined(separator: " → ") }
}

/// Regras do cadastro. Os nomes reservados são os dos comandos do app.
public enum CustomCommandRules {
    public static let nameLimit = 64
    /// Total de etapas depois de expandir os comandos aninhados, com o prompt principal.
    public static let stepLimit = 50

    /// Sem espaços nas pontas e sem uma barra inicial.
    public static func normalizedName(_ text: String) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.hasPrefix("/") ? String(text.dropFirst()) : text
    }

    /// Chave de comparação: caixa e forma de acentuação não diferenciam nomes.
    public static func key(_ name: String) -> String { name.precomposedStringWithCanonicalMapping.lowercased() }

    public static func find(_ name: String, in commands: [CustomCommand]) -> CustomCommand? {
        let key = key(name)
        return commands.first { Self.key($0.name) == key }
    }

    public static func isReserved(_ name: String, _ reserved: [String]) -> Bool {
        let key = key(name)
        return reserved.contains { Self.key($0) == key }
    }

    public static func nameIssue(_ text: String, editing id: CustomCommandID?, in commands: [CustomCommand], reserved: [String]) -> CustomCommandIssue? {
        let name = normalizedName(text)
        guard let first = name.unicodeScalars.first else { return .emptyName }
        guard CharacterSet.alphanumerics.contains(first),
              name.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_" }) else { return .invalidName }
        if name.count > nameLimit { return .longName }
        if isReserved(name, reserved) { return .reservedName(name) }
        return find(name, in: commands.filter { $0.id != id }) == nil ? nil : .repeatedName(name)
    }

    public static func promptIssue(_ prompt: String) -> CustomCommandIssue? {
        prompt.contains { !$0.isWhitespace } ? nil : .emptyPrompt
    }

    /// Confere as etapas do comando editado e o efeito dele nos outros cadastros.
    public static func stepsIssue(_ command: CustomCommand, in commands: [CustomCommand], reserved: [String]) -> CustomCommandIssue? {
        let all = commands.filter { $0.id != command.id } + [command]
        let byID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        if let issue = graphIssue(command, byID: byID, reserved: reserved) { return issue }
        var counts: [CustomCommandID: Int] = [:]
        if count(command, byID: byID, known: &counts) > stepLimit { return .tooManySteps }
        // Outro cadastro que já passava do limite não impede este; só o que esta mudança estoura.
        let previous = Dictionary(commands.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var before: [CustomCommandID: Int] = [:]
        let pushed = all.contains { other in
            other.id != command.id && reaches(command.id, from: other, byID: byID)
                && count(other, byID: byID, known: &counts) > stepLimit && count(other, byID: previous, known: &before) <= stepLimit
        }
        return pushed ? .tooManySteps : nil
    }

    public static func references(to id: CustomCommandID, in commands: [CustomCommand]) -> [CustomCommand] {
        commands.filter { $0.id != id && ($0.before + $0.after).contains { $0.source == .custom(id) } }
    }

    /// Junta o complemento digitado, sem mexer no prompt.
    public static func compose(prompt: String, arguments: String) -> String {
        let arguments = arguments.trimmingCharacters(in: .whitespacesAndNewlines)
        return arguments.isEmpty ? prompt : prompt + "\n\n" + arguments
    }

    /// Etapas na ordem em que rodam, com os comandos aninhados já abertos.
    public static func expand(_ command: CustomCommand, arguments: String, in commands: [CustomCommand],
                              reserved: [String]) -> Result<[CommandSequence.Step], CustomCommandIssue> {
        let byID = Dictionary((commands.filter { $0.id != command.id } + [command]).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        if isReserved(command.name, reserved) { return .failure(.reservedName(command.name)) }
        if let issue = graphIssue(command, byID: byID, reserved: reserved) { return .failure(issue) }
        var counts: [CustomCommandID: Int] = [:]
        guard count(command, byID: byID, known: &counts) <= stepLimit else { return .failure(.tooManySteps) }

        func open(_ command: CustomCommand, _ arguments: String, _ phase: CommandSequence.Phase?) -> [CommandSequence.Step] {
            func steps(_ list: [CommandStep], _ own: CommandSequence.Phase) -> [CommandSequence.Step] {
                list.flatMap { step -> [CommandSequence.Step] in
                    let phase = phase ?? own
                    switch step.source {
                    case .custom(let id): return byID[id].map { open($0, step.arguments, phase) } ?? []
                    case .app(let name): return [.init(name: name, phase: phase, action: .app(name))]
                    case .agent(let provider, let name):
                        let arguments = step.arguments.trimmingCharacters(in: .whitespacesAndNewlines)
                        return [.init(name: name, phase: phase, action: .agent(provider, name, arguments))]
                    }
                }
            }
            let main = CommandSequence.Step(name: command.name, phase: phase ?? .main, action: .prompt(compose(prompt: command.prompt, arguments: arguments)))
            return steps(command.before, .before) + [main] + steps(command.after, .after)
        }
        return .success(open(command, arguments, nil))
    }

    /// Ciclo, etapa ausente ou com nome tomado pelo app, em qualquer nível. Cada comando é visitado uma vez.
    private static func graphIssue(_ command: CustomCommand, byID: [CustomCommandID: CustomCommand], reserved: [String]) -> CustomCommandIssue? {
        var done: Set<CustomCommandID> = []
        func visit(_ command: CustomCommand, _ path: [CustomCommand]) -> CustomCommandIssue? {
            if let start = path.firstIndex(where: { $0.id == command.id }) { return .cycle((path[start...] + [command]).map(\.name)) }
            guard !done.contains(command.id) else { return nil }
            if !path.isEmpty, isReserved(command.name, reserved) { return .reservedName(command.name) }
            for step in command.before + command.after {
                guard case .custom(let id) = step.source else { continue }
                guard let next = byID[id] else { return .missingStep }
                if let issue = visit(next, path + [command]) { return issue }
            }
            done.insert(command.id)
            return nil
        }
        return visit(command, [])
    }

    private static func reaches(_ id: CustomCommandID, from command: CustomCommand, byID: [CustomCommandID: CustomCommand]) -> Bool {
        var seen: Set<CustomCommandID> = [], pending = [command]
        while let next = pending.popLast() {
            for step in next.before + next.after {
                guard case .custom(let child) = step.source else { continue }
                if child == id { return true }
                if seen.insert(child).inserted, let command = byID[child] { pending.append(command) }
            }
        }
        return false
    }

    /// Conta sem abrir as etapas: o total cresce com o dobro a cada nível e para logo acima do limite.
    private static func count(_ command: CustomCommand, byID: [CustomCommandID: CustomCommand], known: inout [CustomCommandID: Int]) -> Int {
        if let total = known[command.id] { return total }
        known[command.id] = 0 // Um ciclo em outro cadastro não prende a conta.
        var total = 1
        for step in command.before + command.after {
            if case .custom(let id) = step.source { total += byID[id].map { count($0, byID: byID, known: &known) } ?? 0 } else { total += 1 }
            total = min(total, stepLimit + 1)
        }
        known[command.id] = total
        return total
    }
}
