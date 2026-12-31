import Foundation
import Observation
import Domain

/// Pedido de operação externa: o que será feito, onde e com qual conta.
public struct OperationRequest: Sendable {
    public var kind: String
    public var title: AppText
    public var target: String
    /// O destino no idioma da interface, quando o app escreve parte dele. `target` continua identificando a operação.
    public var targetText: AppText?
    public var account: String?
    public var detail: AppText?
    public var isDestructive: Bool
    public var reconcile: (@MainActor @Sendable () async -> Bool)?
    public var perform: @MainActor @Sendable () async -> ExternalOperation.Outcome

    public init(kind: String, title: AppText, target: String, targetText: AppText? = nil, account: String? = nil, detail: AppText? = nil,
                isDestructive: Bool = false, reconcile: (@MainActor @Sendable () async -> Bool)? = nil,
                perform: @escaping @MainActor @Sendable () async -> ExternalOperation.Outcome) {
        self.kind = kind
        self.title = title
        self.target = target
        self.targetText = targetText
        self.account = account
        self.detail = detail
        self.isDestructive = isDestructive
        self.reconcile = reconcile
        self.perform = perform
    }

    var key: String { "\(kind)|\(target)" }
}

/// Coordena confirmação, execução única, bloqueio de duplicados e reconciliação
/// de operações com efeito externo.
@MainActor
@Observable
public final class OperationsController {
    public private(set) var awaitingConfirmation: OperationRequest?
    public private(set) var lastMessage: AppText?
    private var operations: [String: ExternalOperation] = [:]
    private var requests: [String: OperationRequest] = [:]

    public init() {}

    public func state(for kind: String, target: String) -> ExternalOperation.State? {
        operations["\(kind)|\(target)"]?.state
    }

    /// Apresenta a confirmação. Retorna `false` se há operação igual pendente ou desconhecida.
    @discardableResult
    public func request(_ request: OperationRequest) -> Bool {
        if let existing = operations[request.key] {
            switch existing.state {
            case .pending, .unknown: return false
            default: break
            }
        }
        awaitingConfirmation = request
        return true
    }

    public func dismiss() { awaitingConfirmation = nil }

    public func confirm() async {
        guard let request = awaitingConfirmation else { return }
        awaitingConfirmation = nil
        var op = operations[request.key].flatMap { $0.canRetry ? $0 : nil }
            ?? ExternalOperation(kind: request.kind, target: request.target)
        guard op.begin() else { return }
        operations[request.key] = op
        requests[request.key] = request
        let outcome = await request.perform()
        op.finish(outcome)
        operations[request.key] = op
        switch outcome {
        case .confirmed: lastMessage = AppText("core.titleCompleted", "\(request.title): concluído.", request.title)
        case .recoverableFailure(let message): lastMessage = message
        case .unknown: lastMessage = AppText("core.titleResultNotConfirmedCheckBefore", "\(request.title): resultado não confirmado. Verifique antes de tentar de novo.", request.title)
        }
    }

    /// Consulta o estado remoto após resultado desconhecido.
    public func reconcile(kind: String, target: String) async {
        let key = "\(kind)|\(target)"
        guard var op = operations[key], op.state == .unknown else { return }
        let found = await requests[key]?.reconcile?() ?? false
        op.reconciled(found: found)
        operations[key] = op
    }

    public func clearMessage() { lastMessage = nil }
}

public enum InboxFilterKind: String, CaseIterable, Sendable {
    case all, unread, assignments, mentions
}

public struct InboxEntry: Identifiable, Hashable, Sendable {
    public var item: InboxItem
    public var isUnread: Bool
    public var id: String { item.id }
    public init(item: InboxItem, isUnread: Bool) {
        self.item = item
        self.isUnread = isUnread
    }
}

public enum InboxAggregator {
    public static func merge(_ sources: [[InboxItem]], read: Set<String>) -> [InboxEntry] {
        var seen = Set<String>()
        var items: [InboxItem] = []
        for item in sources.joined() where seen.insert(item.id).inserted { items.append(item) }
        return items
            .sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
            .map { InboxEntry(item: $0, isUnread: !read.contains($0.id)) }
    }

    public static func filter(_ entries: [InboxEntry], _ kind: InboxFilterKind) -> [InboxEntry] {
        switch kind {
        case .all: entries
        case .unread: entries.filter(\.isUnread)
        case .assignments: entries.filter { $0.item.kind == .assignment }
        case .mentions: entries.filter { $0.item.kind == .mention }
        }
    }

    public static func unreadCount(_ entries: [InboxEntry], source: ConnectorID) -> Int {
        entries.filter { $0.isUnread && $0.item.source == source }.count
    }
}
