import Foundation
import Observation
import Domain

/// Mensagem de uma conversa aberta. A linha lê só o seu nó, e o texto que chega atualiza só ele.
@MainActor
@Observable
public final class MessageNode: Identifiable {
    public nonisolated let id: UUID
    public fileprivate(set) var message: Message
    /// O que a tela desenha: a mensagem, com o texto entregue em blocos enquanto a resposta do agente chega.
    public fileprivate(set) var shown: Message
    /// O texto só repete uma pergunta com o cartão aberto: a linha não aparece até ela ser respondida.
    public fileprivate(set) var repeatsQuestion = false
    @ObservationIgnored fileprivate var reveal: StreamReveal?
    /// Texto na tela, lido sem observar: quem o usa não é refeito a cada trecho.
    fileprivate var unobservedText: String { _shown.text }

    fileprivate init(_ message: Message) {
        self.id = message.id
        self.message = message
        var shown = message
        if message.isStreamingAnswer { shown.text = "" }
        self.shown = shown
    }
}

/// Atividade de uma conversa aberta, com a saída completa.
@MainActor
@Observable
public final class ActivityNode: Identifiable {
    public nonisolated let id: String
    public fileprivate(set) var item: ActivityItem

    fileprivate init(_ item: ActivityItem) {
        self.id = item.id
        self.item = item
    }
}

/// Bloco da conversa. `block` guarda a estrutura: o texto das mensagens e a saída das atividades ficam nos nós.
@MainActor
@Observable
public final class BlockNode: Identifiable {
    public nonisolated let id: String
    public fileprivate(set) var block: ConversationTurn.Block

    fileprivate init(_ block: ConversationTurn.Block) {
        self.id = block.id
        self.block = block
    }
}

/// Conversa montada na tela, derivada de uma `AgentSession`. O agrupamento em turnos continua em
/// `ConversationTurn.blocks` e só roda quando a estrutura muda; texto e saída atualizam um nó cada.
@MainActor
@Observable
public final class SessionTimeline {
    /// Ordem dos blocos; muda só quando entra, sai ou troca de lugar um bloco.
    public private(set) var blockIDs: [String] = []
    /// Cresce quando algo visível muda. Saída de ação não conta: o grupo começa fechado.
    public private(set) var contentRevision = 0
    /// Cresce quando algo visível muda na tela. O texto retido da resposta em andamento não conta.
    public private(set) var shownRevision = 0
    /// Estado dos comandos mais recentes, para anunciar início e fim.
    public private(set) var commandStates: [String: ActivityItem.State] = [:]

    @ObservationIgnored private var blocks: [String: BlockNode] = [:]
    @ObservationIgnored private var messages: [UUID: MessageNode] = [:]
    @ObservationIgnored private var activities: [String: ActivityNode] = [:]
    @ObservationIgnored private var messageOrder: [UUID] = []
    @ObservationIgnored private var activityOrder: [String] = []
    @ObservationIgnored private var run: RunKey?
    @ObservationIgnored private var hidesActivity: Bool
    /// Montagens completas da estrutura; usado pelos testes e pelo diagnóstico.
    @ObservationIgnored public private(set) var rebuilds = 0

    /// O que `ConversationTurn.blocks` lê da sessão além de mensagens e atividades.
    private struct RunKey: Equatable {
        let activeRunID: RunID?
        let isActive: Bool
        let startedAt: Date?
        let subagents: [SubagentInfo]
        let subagentRuns: [String: SubagentRun]

        init(_ session: AgentSession) {
            activeRunID = session.activeRunID
            isActive = session.status.isActive
            startedAt = session.runStartedAt
            subagents = session.subagents
            subagentRuns = session.subagentRuns
        }
    }

    /// Mensagens que já existiam quando a conversa foi montada: `nil` para as terminadas e o texto da resposta
    /// em andamento. Serve à tela para não repetir o surgimento do que já estava ali.
    @ObservationIgnored public private(set) var openingMessages: [UUID: String?] = [:]
    /// `entranceKeys` do que já existia quando a conversa foi montada, pelo mesmo motivo.
    @ObservationIgnored public private(set) var openingKeys: Set<String> = []
    /// O mesmo que `openingKeys`, para o que existe agora.
    public var entranceKeys: Set<String> { Set(blocks.values.flatMap(\.block.entranceKeys)) }
    /// O mesmo que `openingMessages`, para o que a tela mostra agora.
    public var shownMessages: [UUID: String?] { messages.mapValues { $0.shown.isStreamingAnswer ? $0.shown.text : nil } }
    /// Textos na tela num bloco, sem observar as mensagens.
    public func unobservedTexts(_ blockID: String) -> [String] {
        let shown: [UUID] = switch blocks[blockID]?.block {
        case .message(let message): [message.id]
        case .turn(let turn): turn.segments.compactMap(\.message?.id)
        case .segment, .turnFiles, .activities, nil: []
        }
        return shown.compactMap { messages[$0]?.unobservedText }
    }
    @ObservationIgnored private let pacing: RevealPacing
    /// Janela mais ativa entre as que mostram a conversa.
    @ObservationIgnored private var activity: WindowActivity
    /// Segura o texto já mostrado durante uma troca de estado, para ela gerar uma mudança só.
    @ObservationIgnored private var isHolding = false
    /// Mensagens com texto retido à espera do prazo.
    @ObservationIgnored private var held: Set<UUID> = []
    /// Alguma mensagem estava escondida na última comparação completa.
    @ObservationIgnored private var hidesRepetition = false
    /// Uma espera só por conversa, cancelada quando a conversa sai da memória.
    @ObservationIgnored private let timer = RevealTimer()

    init(_ session: AgentSession, hidesActivity: Bool, pacing: RevealPacing = RevealPacing(), activity: WindowActivity = .focused) {
        self.activity = activity
        self.hidesActivity = hidesActivity
        self.pacing = pacing
        for message in session.messages {
            openingMessages.updateValue(message.isStreamingAnswer ? message.text : nil, forKey: message.id)
        }
        // O que já existe quando a conversa é montada aparece de imediato.
        for message in session.messages where message.isStreamingAnswer {
            let node = MessageNode(message)
            node.reveal = newReveal(showing: message.text)
            node.shown = message
            messages[message.id] = node
        }
        sync(session)
    }

    private func newReveal(showing text: String = "") -> StreamReveal {
        let pace = pacing.pace(activity) ?? (pacing.interval, pacing.idle)
        return StreamReveal(showing: text, interval: pace.interval, idle: pace.idle)
    }

    /// Segura a tela até `setActivity`, enquanto os dados atrasados entram.
    func hold() { isHolding = true }

    /// Troca o ritmo da resposta em andamento. De volta à vista ou ao foco, tudo o que chegou aparece de uma vez.
    func setActivity(_ new: WindowActivity) {
        guard new != activity || isHolding else { return }
        isHolding = false
        let catchesUp = new.catchesUp(from: activity)
        let changesPace = new != activity
        activity = new
        if changesPace { timer.cancel() }
        guard let pace = pacing.pace(new) else { return }
        let now = pacing.now()
        var changed = false
        for node in messages.values where node.message.isStreamingAnswer {
            var reveal = node.reveal ?? newReveal()
            if changesPace { reveal.setPace(interval: pace.interval, idle: pace.idle, now: now) }
            // O texto que entrou enquanto a tela estava segura segue o prazo normal quando o estado é o mesmo.
            if catchesUp { reveal.releaseAll(node.message.text, now: now) } else { reveal.update(node.message.text, now: now) }
            node.reveal = reveal
            if reveal.deadline == nil { held.remove(node.id) } else { held.insert(node.id) }
            let shown = node.message.showing(reveal.displayed)
            if node.shown != shown { node.shown = shown; changed = true }
        }
        if changed { shownRevision += 1 }
        schedule()
    }

    /// Atualiza `shown` a partir da mensagem. Devolve `true` quando o que está na tela mudou.
    private func present(_ node: MessageNode) -> Bool {
        var shown = node.message
        if shown.isStreamingAnswer {
            // Sem janela à vista, o texto espera no nó. `setActivity` o mostra na volta.
            guard !isHolding, pacing.pace(activity) != nil else { return false }
            var reveal = node.reveal ?? newReveal()
            reveal.update(shown.text, now: pacing.now())
            node.reveal = reveal
            if reveal.deadline == nil { held.remove(node.id) } else { held.insert(node.id) }
            shown.text = reveal.displayed
        } else {
            node.reveal = nil
            held.remove(node.id)
        }
        guard node.shown != shown else { return false }
        node.shown = shown
        return true
    }

    /// Confere se a mensagem só repete uma pergunta pendente do mesmo turno. Devolve `true` quando isso mudou.
    private func checkRepetition(_ node: MessageNode, in session: AgentSession) -> Bool {
        let message = node.message
        let repeats = message.role == .agent && session.pendingQuestions.contains {
            $0.runID == message.runID && $0.isRestated(by: message.text, partial: message.isStreamingAnswer)
        }
        guard node.repeatsQuestion != repeats else { return false }
        node.repeatsQuestion = repeats
        return true
    }

    /// Agenda a próxima entrega. Um prazo que só ficou mais distante não troca a espera em curso.
    private func schedule() {
        guard !isHolding, pacing.pace(activity) != nil, let deadline = held.compactMap({ messages[$0]?.reveal?.deadline }).min() else {
            timer.cancel()
            return
        }
        if let pending = timer.deadline, pending <= deadline { return }
        timer.start(deadline: deadline, Task { [weak self, sleep = pacing.sleep] in
            do { try await sleep(deadline) } catch { return }
            guard !Task.isCancelled else { return }
            self?.revealDue()
        })
    }

    private func revealDue() {
        timer.finish()
        var changed = false
        for id in held {
            guard let node = messages[id] else { held.remove(id); continue }
            if present(node) { changed = true }
        }
        if changed { shownRevision += 1 }
        schedule()
    }

    public func block(_ id: String) -> BlockNode? { blocks[id] }
    public func message(_ id: UUID) -> MessageNode? { messages[id] }
    public func activity(_ id: String) -> ActivityNode? { activities[id] }

    func setHidesActivity(_ hides: Bool, in session: AgentSession) {
        guard hides != hidesActivity else { return }
        hidesActivity = hides
        if rebuild(session) { shownRevision += 1 }
    }

    /// Texto ou saída acrescentados a itens que já existem. Devolve `false` quando a estrutura também mudou.
    func syncStream(_ session: AgentSession, message: UUID?, activities ids: [String]) -> Bool {
        if let message {
            guard let node = messages[message], let new = session.messages.last(where: { $0.id == message }) else { return false }
            if node.message != new {
                node.message = new
                contentRevision += 1
                let presented = present(node)
                if checkRepetition(node, in: session) || presented { shownRevision += 1 }
                if node.repeatsQuestion { hidesRepetition = true }
                schedule()
            }
        }
        for id in ids {
            guard let new = session.activities.last(where: { $0.id == id }) else { continue }
            guard let node = activities[id], !new.carriesPatch else { return false }
            if node.item != new { node.item = new }
        }
        return true
    }

    /// Compara tudo com a sessão e refaz os blocos só se a estrutura mudou.
    func sync(_ session: AgentSession) {
        var structural = false
        var visible = false
        var onScreen = false

        for message in session.messages {
            if let node = messages[message.id] {
                guard node.message != message else { continue }
                if node.message.structure != message.structure { structural = true }
                node.message = message
                visible = true
                if present(node) { onScreen = true }
            } else {
                let node = MessageNode(message)
                _ = present(node)
                messages[message.id] = node
                structural = true
            }
        }
        // Sem pergunta pendente nem linha escondida, não há o que conferir.
        if !session.pendingQuestions.isEmpty || hidesRepetition {
            hidesRepetition = false
            for message in session.messages {
                guard let node = messages[message.id] else { continue }
                if checkRepetition(node, in: session) { onScreen = true }
                if node.repeatsQuestion { hidesRepetition = true }
            }
        }
        let messageOrder = session.messages.map(\.id)
        if messageOrder != self.messageOrder {
            self.messageOrder = messageOrder
            structural = true
            if messages.count != messageOrder.count {
                let kept = Set(messageOrder)
                messages = messages.filter { kept.contains($0.key) }
            }
        }

        for item in session.activities {
            if let node = activities[item.id] {
                guard node.item != item else { continue }
                if node.item.structure != item.structure { structural = true }
                node.item = item
                onScreen = true
            } else {
                activities[item.id] = ActivityNode(item)
                structural = true
            }
        }
        let activityOrder = session.activities.map(\.id)
        if activityOrder != self.activityOrder {
            self.activityOrder = activityOrder
            structural = true
            if activities.count != activityOrder.count {
                let kept = Set(activityOrder)
                activities = activities.filter { kept.contains($0.key) }
            }
        }

        var rebuilt = false
        if structural || run != RunKey(session) { rebuilt = rebuild(session) } else if visible { contentRevision += 1 }
        if rebuilt || onScreen { shownRevision += 1 }
        held.formIntersection(messages.keys)
        schedule()
    }

    /// Devolve `true` quando algum bloco mudou.
    private func rebuild(_ session: AgentSession) -> Bool {
        rebuilds += 1
        run = RunKey(session)
        var structure = session
        structure.messages = session.messages.map(\.structure)
        structure.activities = session.activities.map(\.structure)
        let new = ConversationTurn.blocks(in: structure, hideActivity: hidesActivity)
        let ids = new.map(\.id)
        if rebuilds == 1 { openingKeys = Set(new.flatMap(\.entranceKeys)) }
        var changed = false
        for block in new {
            if let node = blocks[block.id] {
                if node.block != block { node.block = block; changed = true }
            } else {
                blocks[block.id] = BlockNode(block)
                changed = true
            }
        }
        if ids != blockIDs {
            if blocks.count != ids.count {
                let kept = Set(ids)
                blocks = blocks.filter { kept.contains($0.key) }
            }
            blockIDs = ids
            changed = true
        }
        let commands = Dictionary(session.activities.suffix(50).filter { $0.kind == .command }.map { ($0.id, $0.state) },
                                  uniquingKeysWith: { $1 })
        if commands != commandStates { commandStates = commands }
        if changed { contentRevision += 1 }
        return changed
    }
}

/// Guarda a espera em curso e a cancela junto com a conversa.
@MainActor
private final class RevealTimer {
    private(set) var deadline: Duration?
    private var task: Task<Void, Never>?

    func start(deadline: Duration, _ task: Task<Void, Never>) {
        cancel()
        self.deadline = deadline
        self.task = task
    }

    /// A espera terminou sozinha.
    func finish() {
        deadline = nil
        task = nil
    }

    func cancel() {
        task?.cancel()
        finish()
    }

    isolated deinit { task?.cancel() }
}

extension Message {
    /// Resposta do agente ainda chegando, a única entregue em blocos.
    var isStreamingAnswer: Bool { role == .agent && state == .streaming }

    func showing(_ text: String) -> Message {
        var copy = self
        copy.text = text
        return copy
    }

    /// Só o que decide o agrupamento em turnos.
    var structure: Message {
        var copy = self
        copy.text = ""
        copy.contextSnapshot = []
        copy.providerCheckpoint = nil
        copy.attachments = nil
        return copy
    }
}

extension ActivityItem {
    /// A saída de uma alteração de arquivo é o próprio diff, mostrado na lista de arquivos do turno.
    var carriesPatch: Bool { kind == .fileChange }

    /// Sem a saída, que a linha expandida lê do seu nó.
    var structure: ActivityItem {
        guard !carriesPatch, !output.isEmpty || outputTruncated else { return self }
        var copy = self
        copy.replaceOutput("")
        return copy
    }
}
