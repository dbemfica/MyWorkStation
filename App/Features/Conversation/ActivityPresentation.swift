import Foundation
import Domain
import Application

extension ConversationTurn.Status {
    /// Verde só durante a execução; o turno concluído fica em cinza.
    var tone: Tone {
        switch self {
        case .working: .busy
        case .completed: .neutral
        case .failed: .error
        case .interrupted: .warning
        }
    }
}

/// Como o cabeçalho de um grupo de ações se apresenta. Falhas de comando não destacam o grupo:
/// o erro fica dentro do item, recolhido, e o status da conversa não muda por causa dele.
enum ActivityGroupPresentation {
    struct Header: Equatable {
        /// Símbolo do estado; `nil` enquanto há ação em andamento (mostra um indicador de progresso).
        let symbol: String?
        let tone: Tone
        let isRunning: Bool
    }

    static func header(for items: [ActivityItem]) -> Header {
        if items.contains(where: { $0.state == .running }) {
            return Header(symbol: nil, tone: .busy, isRunning: true)
        }
        return Header(symbol: "checkmark.circle.fill", tone: .good, isRunning: false)
    }

    /// Ação que dá título ao grupo: a mais recente em andamento ou, sem nenhuma, a última executada.
    static func current(in items: [ActivityItem]) -> ActivityItem? {
        items.last { $0.state == .running } ?? items.last
    }
}

/// Como uma ação se apresenta na linha. A linha recolhida não mostra o erro em destaque;
/// a expansão mostra a saída e o código de saída.
struct ActivityRowPresentation {
    let item: ActivityItem

    var statusTone: Tone {
        switch item.state {
        case .running: .busy
        case .completed: .good
        case .failed, .declined: .neutral
        }
    }

    var exitLabel: String? {
        item.exitCode.map { "Código de saída: \($0)" }
    }
}

/// Textos e estado do grupo de subagentes. O cabeçalho conta quem trabalha; sem ninguém trabalhando, conta falhas e interrupções.
enum SubagentGroupPresentation {
    static func header(_ subagents: [ConversationTurn.Subagent]) -> ActivityGroupPresentation.Header {
        subagents.contains { $0.info.status.isActive }
            ? .init(symbol: nil, tone: .busy, isRunning: true)
            : .init(symbol: "checkmark.circle.fill", tone: .good, isRunning: false)
    }

    static func title(_ subagents: [ConversationTurn.Subagent]) -> String {
        let count = subagents.count
        let total = "\(count) \(count == 1 ? "subagente" : "subagentes")"
        func number(_ matches: (SessionStatus) -> Bool) -> Int { subagents.filter { matches($0.info.status) }.count }
        let running = number(\.isActive), failed = number { $0 == .failed }, paused = number { $0 == .paused }
        if running > 0 { return count == 1 ? "\(total) · em andamento" : "\(total) · \(running) em andamento" }
        var parts = [total]
        if failed > 0 { parts.append("\(failed) \(failed == 1 ? "falhou" : "falharam")") }
        if paused > 0 { parts.append("\(paused) \(paused == 1 ? "interrompido" : "interrompidos")") }
        return parts.joined(separator: " · ")
    }

    /// Quantidade de ações e duração. O que o provedor não informa fica de fora.
    static func detail(_ subagent: ConversationTurn.Subagent, actions: Int) -> String {
        var parts: [String] = []
        if actions > 0 { parts.append("\(actions) \(actions == 1 ? "ação" : "ações")") }
        if let duration = subagent.duration { parts.append(DurationFormat.text(duration)) }
        return parts.joined(separator: " · ")
    }
}

/// Separa as ações do agente, as dos subagentes e as alterações de arquivo, que têm grupo próprio na conversa.
struct ActivityGroups {
    enum Kind: Hashable { case actions, subagents, files }

    struct SubagentActions: Identifiable {
        let subagent: ConversationTurn.Subagent
        let items: [ActivityItem]
        var id: String { subagent.id }
    }

    let actions: [ActivityItem]
    let subagents: [SubagentActions]
    /// Alterações que a lista de arquivos ainda não cobre: em andamento, com falha ou sem diff legível.
    let fileChanges: [ActivityItem]
    let files: [PatchFile]
    /// Grupos com conteúdo, na ordem em que cada tipo apareceu primeiro.
    let order: [Kind]

    init(items: [ActivityItem], files: [PatchFile], subagents: [ConversationTurn.Subagent] = []) {
        self.files = files
        let known = Set(subagents.map(\.id))
        let others = items.filter { $0.kind != .fileChange }
        // Ação de um subagente sem registro continua com as do agente, para não sumir.
        actions = others.filter { item in item.subagentID.map { !known.contains($0) } ?? true }
        let owned = Dictionary(grouping: others, by: \.subagentID)
        self.subagents = subagents.map { SubagentActions(subagent: $0, items: owned[$0.id] ?? []) }
        fileChanges = items.filter { $0.kind == .fileChange && (files.isEmpty || $0.state != .completed) }

        // Sem horário conhecido, o grupo vai para o fim.
        func start(_ dates: [Date?]) -> Date { dates.compactMap(\.self).min() ?? .distantFuture }
        var starts: [(kind: Kind, date: Date)] = []
        if !actions.isEmpty { starts.append((.actions, start(actions.map(\.startedAt)))) }
        if !subagents.isEmpty { starts.append((.subagents, start(subagents.map(\.startedAt)))) }
        if !files.isEmpty || !fileChanges.isEmpty {
            starts.append((.files, start(items.filter { $0.kind == .fileChange }.map(\.startedAt))))
        }
        order = starts.enumerated().sorted { ($0.element.date, $0.offset) < ($1.element.date, $1.offset) }.map(\.element.kind)
    }

    var hasFiles: Bool { order.contains(.files) }
    var fileCount: Int { files.isEmpty ? fileChanges.count : files.count }
}

/// Total de arquivos no fim do turno.
enum TurnFilesPresentation {
    /// O ponto de restauração cobre também o que os comandos alteraram. Sem ele, o total só acrescenta algo
    /// quando as alterações informadas pelo agente estão em mais de um trecho.
    static func files(of turn: ConversationTurn, checkpoint: [PatchFile], reported: () -> [PatchFile]) -> [PatchFile] {
        guard turn.status != .working else { return [] }
        if !checkpoint.isEmpty { return checkpoint }
        return turn.changesFilesInManySegments ? reported() : []
    }

    static func count(_ number: Int) -> String { "\(number) \(number == 1 ? "arquivo" : "arquivos")" }
}
