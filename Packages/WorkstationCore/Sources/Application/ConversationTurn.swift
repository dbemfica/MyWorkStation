import Foundation
import Domain

public struct ConversationTurn: Hashable, Sendable, Identifiable {
    public enum Status: Hashable, Sendable {
        case working, completed, failed, interrupted
    }

    /// Subagente chamado no turno, com o horário em que trabalhou.
    public struct Subagent: Hashable, Sendable, Identifiable {
        public let info: SubagentInfo
        public let startedAt: Date?
        public let completedAt: Date?
        public var id: String { info.id }

        public init(info: SubagentInfo, startedAt: Date?, completedAt: Date?) {
            self.info = info
            self.startedAt = startedAt
            self.completedAt = completedAt
        }

        /// Só depois do fim: em andamento, o tempo do turno já aparece no cabeçalho.
        public var duration: TimeInterval? {
            guard let startedAt, let completedAt else { return nil }
            return max(0, completedAt.timeIntervalSince(startedAt))
        }
    }

    /// Um texto do agente e o que ele fez até o texto seguinte.
    public struct Segment: Hashable, Sendable, Identifiable {
        /// Vem da mensagem, e não das ações, para o grupo aberto na tela continuar aberto quando chegam outras.
        public let id: String
        /// Pedido que iniciou o turno.
        public let promptID: UUID?
        /// `nil` no trecho que abre o turno e nos que ficam abaixo de uma mensagem já exibida em outro bloco.
        public let message: Message?
        /// Em ordem de início. Inclui as dos subagentes do trecho.
        public let activities: [ActivityItem]
        /// Chamados neste trecho.
        public let subagents: [Subagent]

        public var hasActivity: Bool { !activities.isEmpty || !subagents.isEmpty }
        var changesFiles: Bool { activities.contains { $0.kind == .fileChange } }
        /// Chave do surgimento na tela. O `id` não basta: o trecho que abre o turno tem o mesmo em todos os turnos.
        public var entranceKey: String { "\(promptID?.uuidString ?? "")/\(id)" }
    }

    public enum Block: Hashable, Sendable, Identifiable {
        case message(Message)
        case activities(id: String, [ActivityItem])
        case turn(ConversationTurn)
        /// Ações feitas depois de uma mensagem que saiu do bloco do turno, como a resposta a uma orientação.
        case segment(Segment)
        /// Total de arquivos de um turno que continua depois do próprio bloco.
        case turnFiles(ConversationTurn)

        public var id: String {
            switch self {
            case .message(let message): "m-\(message.id)"
            case .activities(let id, _): id
            case .turn(let turn): turn.id
            case .segment(let segment): segment.id
            case .turnFiles(let turn): "files-\(turn.id)"
            }
        }

        /// O que deste bloco surge aos poucos na tela. A resposta do agente fica de fora: o texto dela já surge por blocos.
        public var entranceKeys: [String] {
            switch self {
            case .message(let message): message.role == .user ? [id] : []
            case .activities: [id]
            case .turn(let turn): [id] + turn.segments.filter(\.hasActivity).map(\.entranceKey)
            case .segment(let segment): [segment.entranceKey]
            case .turnFiles: []
            }
        }

        /// Comando que o usuário rodou com `!`: ocupa um bloco `activities` só dele.
        public var userCommand: ActivityItem? {
            guard case .activities(_, let items) = self, items.count == 1, let item = items.first, item.isUserCommand else { return nil }
            return item
        }
    }

    public let id: String
    public let promptID: UUID?
    /// Agente, conta, modelo e esforço com que o turno foi enviado, mesmo se a escolha da conversa mudar depois.
    public let selection: AgentSelection?
    public var providerID: ConnectorID? { selection?.providerID }
    public let status: Status
    public let messages: [Message]
    /// Todas as ações do turno, inclusive as que aparecem depois do bloco dele.
    public let activities: [ActivityItem]
    /// O que o bloco do turno mostra, em ordem cronológica.
    public let segments: [Segment]
    /// O turno segue em outros blocos, abaixo de uma orientação, resposta ou aviso.
    public let continues: Bool
    /// Mais de um trecho alterou arquivos.
    public let changesFilesInManySegments: Bool
    /// Na ordem em que foram chamados.
    public let subagents: [Subagent]
    /// Imagens geradas no turno. São resultado, não detalhe: ficam mesmo com as ações ocultas.
    public let generatedImages: [ActivityItem]
    private let timing: TurnTiming?

    public func duration(at date: Date) -> TimeInterval? {
        timing?.duration(at: date, isActive: status == .working)
    }

    public static func blocks(in session: AgentSession, hideActivity: Bool) -> [Block] {
        var responses: [RunID: [Message]] = [:]
        var prompts: [RunID: Message] = [:]
        var segmentIDs: [UUID: Int] = [:]
        var segment = 0
        for message in session.messages {
            // Orientações e avisos mantêm sua posição entre as respostas do mesmo turno.
            if message.role != .agent { segment += 1 }
            segmentIDs[message.id] = segment
            guard let run = message.runID else { continue }
            if message.role == .agent {
                responses[run, default: []].append(message)
            } else if message.role == .user, message.turnTiming != nil, prompts[run] == nil {
                prompts[run] = message
            }
        }
        let activities = Dictionary(grouping: session.activities.compactMap { item in
            item.runID.map { ($0, item) }
        }, by: { $0.0 }).mapValues { $0.map(\.1) }
        let subagents = hideActivity ? [:] : subagentsByRun(in: session)
        let leadingResponses = responses.mapValues { messages in
            guard let run = messages.first?.runID, let anchor = prompts[run] ?? messages.first else { return [] as [Message] }
            return Array(messages.prefix { segmentIDs[$0.id] == segmentIDs[anchor.id] })
        }
        let embedded = Set(leadingResponses.values.joined().map(\.id))
        let positions = Dictionary(session.messages.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { $1 })
        var layouts: [RunID: Layout] = [:]
        /// O que vem logo abaixo de uma mensagem que está fora do bloco do turno.
        var trailing: [UUID: [Segment]] = [:]
        var endings: [UUID: [RunID]] = [:]
        for run in Set(activities.keys).union(responses.keys).union(prompts.keys).union(subagents.keys) {
            let layout = Layout(messages: session.messages, positions: positions, run: run, prompt: prompts[run],
                                leading: leadingResponses[run] ?? [], responses: responses[run] ?? [],
                                activities: hideActivity ? [] : (activities[run] ?? []).sorted { $0.startedAt < $1.startedAt },
                                subagents: subagents[run] ?? [])
            layouts[run] = layout
            for (id, segment) in layout.trailing { trailing[id, default: []].append(segment) }
            if let last = layout.last { endings[last, default: []].append(run) }
        }
        var turns: [RunID: ConversationTurn] = [:]
        var emitted: Set<RunID> = []
        var result: [Block] = []
        var legacyActivities: [ActivityItem] = []

        func flushActivities() {
            if !hideActivity, let first = legacyActivities.first {
                result.append(.activities(id: "g-\(first.id)", legacyActivities))
            }
            legacyActivities.removeAll()
        }

        func emit(_ run: RunID) {
            guard emitted.insert(run).inserted else { return }
            let items = (activities[run] ?? []).sorted { $0.startedAt < $1.startedAt }
            let messages = leadingResponses[run] ?? []
            let prompt = prompts[run]
            let active = session.activeRunID == run && session.status.isActive
            guard prompt != nil || active || responses[run] != nil || (!hideActivity && !items.isEmpty)
                    || items.contains(where: \.isGeneratedImage) else { return }
            let turnID = prompt.map { "turn-\($0.id)" } ?? "run-\(run.rawValue)"
            let turn = make(id: turnID, prompt: prompt, messages: messages, lastState: responses[run]?.last?.state,
                            activities: items, subagents: subagents[run] ?? [], layout: layouts[run],
                            active: active, hideActivity: hideActivity)
            turns[run] = turn
            result.append(.turn(turn))
        }

        func emitTrailing(after message: UUID) {
            result += (trailing[message] ?? []).map(Block.segment)
            guard !hideActivity else { return }
            for run in endings[message] ?? [] {
                if let turn = turns[run], turn.status != .working { result.append(.turnFiles(turn)) }
            }
        }

        for entry in session.timeline {
            switch entry {
            case .message(let message):
                flushActivities()
                if message.role == .agent {
                    if let run = message.runID {
                        if prompts[run] == nil { emit(run) }
                        if !embedded.contains(message.id) { result.append(.message(message)) }
                    } else {
                        result.append(.turn(make(id: "turn-\(message.id)", messages: [message],
                                                 active: message.state == .streaming && session.status.isActive)))
                    }
                } else {
                    result.append(.message(message))
                    if message.role == .user, let timing = message.turnTiming {
                        if let run = message.runID {
                            emit(run)
                        } else {
                            let active = timing.outcome == nil && timing.startedAt == session.runStartedAt && session.status.isActive
                            result.append(.turn(make(id: "turn-\(message.id)", prompt: message, active: active)))
                        }
                    }
                }
                emitTrailing(after: message.id)
            case .activity(let activity):
                if activity.isUserCommand {
                    // Pedido do usuário: aparece mesmo com as ações do agente ocultas.
                    flushActivities()
                    result.append(.activities(id: "g-\(activity.id)", [activity]))
                } else if let run = activity.runID {
                    flushActivities()
                    if prompts[run] == nil { emit(run) }
                } else {
                    legacyActivities.append(activity)
                }
            }
        }
        flushActivities()
        return result
    }

    /// Sessões antigas não registram o turno do subagente: ele e os horários vêm das ações que o subagente fez.
    private static func subagentsByRun(in session: AgentSession) -> [RunID: [Subagent]] {
        guard !session.subagents.isEmpty else { return [:] }
        let activities = Dictionary(grouping: session.activities.filter { $0.subagentID != nil }, by: { $0.subagentID ?? "" })
        var result: [RunID: [Subagent]] = [:]
        for info in session.subagents {
            let subagent: Subagent
            let runID: RunID?
            if let run = session.subagentRuns[info.id] {
                runID = run.runID
                subagent = Subagent(info: info, startedAt: run.startedAt, completedAt: run.completedAt)
            } else {
                let items = activities[info.id] ?? []
                runID = items.lazy.compactMap(\.runID).first
                subagent = Subagent(info: info, startedAt: items.map(\.startedAt).min(),
                                    completedAt: info.status.isActive ? nil : items.compactMap(\.completedAt).max())
            }
            if let runID { result[runID, default: []].append(subagent) }
        }
        return result
    }

    private static func make(id: String, prompt: Message? = nil, messages: [Message] = [],
                             lastState: Message.State? = nil, activities: [ActivityItem] = [],
                             subagents: [Subagent] = [], layout: Layout? = nil,
                             active: Bool, hideActivity: Bool = false) -> Self {
        let lastState = lastState ?? messages.last?.state
        let status: Status
        switch prompt?.turnTiming?.outcome {
        case .completed: status = .completed
        case .failed: status = .failed
        case .interrupted: status = .interrupted
        case nil:
            if active { status = .working }
            else if prompt?.turnTiming != nil || lastState == .cancelled || lastState == .streaming {
                status = .interrupted
            } else if lastState == .failed || (lastState == nil && activities.contains { $0.state == .failed }) {
                status = .failed
            } else if lastState == nil && activities.contains(where: { $0.state == .declined || $0.state == .running }) {
                status = .interrupted
            } else {
                status = .completed
            }
        }
        return Self(id: id, promptID: prompt?.id, selection: prompt?.selection ?? messages.first?.selection,
                    status: status, messages: messages, activities: hideActivity ? [] : activities,
                    segments: layout?.segments ?? messages.map { Segment(id: "s-\($0.id)", promptID: prompt?.id, message: $0, activities: [], subagents: []) },
                    continues: layout?.last != nil, changesFilesInManySegments: layout?.changesFilesInManySegments ?? false,
                    subagents: subagents,
                    generatedImages: activities.filter(\.isGeneratedImage), timing: prompt?.turnTiming)
    }
}

/// Distribui o que o agente fez numa execução entre os textos dela.
private struct Layout {
    /// Dentro do bloco do turno.
    var segments: [ConversationTurn.Segment] = []
    /// Abaixo de mensagens que têm bloco próprio.
    var trailing: [UUID: ConversationTurn.Segment] = [:]
    /// Última mensagem do turno fora do bloco dele; `nil` quando tudo cabe no bloco.
    var last: UUID?

    var changesFilesInManySegments: Bool {
        (segments + trailing.values).count(where: \.changesFiles) > 1
    }

    init(messages: [Message], positions: [UUID: Int], run: RunID, prompt: Message?, leading: [Message], responses: [Message],
         activities: [ActivityItem], subagents: [ConversationTurn.Subagent]) {
        let opening = [prompt?.id, leading.first?.id, activities.lazy.compactMap(\.afterMessageID).first]
        let start = opening.lazy.compactMap { $0.flatMap { positions[$0] } }.first ?? 0
        // Uma ação tardia não passa para baixo do pedido seguinte.
        let end = messages[min(start + 1, messages.count)...].firstIndex { $0.turnTiming != nil && $0.runID != run } ?? messages.count
        let inside = Set(leading.map(\.id))

        /// Mensagem abaixo da qual o item aparece; `nil` abre o turno.
        func host(_ anchor: UUID?) -> UUID? {
            guard let anchor, let position = positions[anchor] else { return nil }
            if inside.contains(anchor) { return anchor }
            if position >= end { return leading.last?.id }
            return position > start ? anchor : nil
        }

        var called: [UUID?: [ConversationTurn.Subagent]] = [:]
        var hosts: [String: UUID?] = [:]
        for subagent in subagents {
            // Sem registro da chamada, `startedAt` já é o início da primeira ação dele.
            let place = host(subagent.startedAt.flatMap { date in messages[start..<end].last { $0.createdAt <= date }?.id })
            hosts.updateValue(place, forKey: subagent.id)
            called[place, default: []].append(subagent)
        }
        let done = Dictionary(grouping: activities) { item -> UUID? in
            if item.kind != .fileChange, let id = item.subagentID, let place = hosts[id] { return place }
            return host(item.afterMessageID)
        }

        func segment(_ id: String, _ host: UUID?, message: Message? = nil) -> ConversationTurn.Segment {
            .init(id: id, promptID: prompt?.id, message: message, activities: done[host] ?? [], subagents: called[host] ?? [])
        }
        let first = segment("s-inicio", nil)
        segments = (first.hasActivity ? [first] : []) + leading.map { segment("s-\($0.id)", $0.id, message: $0) }
        for id in Set(done.keys).union(called.keys) {
            guard let id, !inside.contains(id) else { continue }
            trailing[id] = segment("s-\(run.rawValue)-\(id)", id)
        }
        last = (responses.map(\.id).filter { !inside.contains($0) } + trailing.keys).max { positions[$0] ?? 0 < positions[$1] ?? 0 }
    }
}

private extension ActivityItem {
    var isGeneratedImage: Bool { kind == .imageGeneration && previewImage != nil }
}
