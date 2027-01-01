import Foundation
import Domain
import Application
import Adapters

/// Operações externas pedidas pelas telas. Todas passam pela confirmação do `OperationsController`.
extension AppModel {
    /// Itens do quadro: os atribuídos à conta ou, se o conector oferecer, todos os abertos do projeto.
    func loadBoard(on connector: ConnectorID, onlyAssigned: Bool, includesCompleted: Bool = false) async throws -> WorkBoard {
        guard let workItems = composition.port(connector, (any WorkItemsPort).self) else { return WorkBoard() }
        let items: [WorkItem]
        if includesCompleted, let history = composition.port(connector, (any AssignedWorkHistoryPort).self) {
            items = try await history.listAssignedIncludingCompleted()
        } else if !onlyAssigned, let board = composition.port(connector, (any BoardPort).self) {
            items = try await board.listOpenItems()
        } else {
            items = try await workItems.listAssigned()
        }
        // Cada projeto pode ter um processo próprio, então os estados são lidos por projeto e tipo.
        let types = Array(Set(items.map { WorkItemType(scope: $0.scope, kind: $0.kind) }))
        let states = try await concurrentMap(types) { type in
            let names = (try? await workItems.states(scope: type.scope, kind: type.kind)) ?? []
            return (type, names, (try? await workItems.statePhases(scope: type.scope, kind: type.kind)) ?? [:])
        }
        return WorkBoard(items: items, states: Dictionary(uniqueKeysWithValues: states.map { ($0.0, $0.1) }),
                         phases: Dictionary(uniqueKeysWithValues: states.map { ($0.0, $0.2) }))
    }

    func loadWorkItemTypes(in project: String, on connector: ConnectorID) async throws -> [String] {
        try await composition.port(connector, (any AssignedWorkHistoryPort).self)?.listWorkItemTypes(in: project) ?? []
    }

    /// Projetos que a conexão alcança; vazio quando o conector não agrupa por projeto.
    func loadProjects(on connector: ConnectorID) async throws -> [String] {
        try await composition.port(connector, (any ProjectsPort).self)?.listProjects() ?? []
    }

    /// Pede a mudança de um item de trabalho.
    func requestChange(of item: WorkItem, _ change: WorkItemChange, title: AppText, on connector: ConnectorID) {
        guard let port = composition.port(connector, (any WorkItemsPort).self) else { return }
        let accepted = operations.request(OperationRequest(
            kind: "work-item-\(item.id)", title: title, target: item.id, account: account(connector),
            detail: .verbatim("“\(item.title)”")) {
                do { _ = try await port.change(item, change); return .confirmed }
                catch CommandError.timedOut { return .unknown }
                catch { return .recoverableFailure(WorkErrorText.describe(error)) }
            })
        if !accepted { showToast(AppText("app.anIdenticalOperationIsAlreadyInProgress", "Já existe uma operação igual em andamento ou aguardando verificação.")) }
    }

    /// Chave do rascunho de resposta: um por conversa ou thread.
    static func messageDraftKey(_ conversation: Conversation, replyTo: TeamsMessage?) -> String {
        conversation.id + (replyTo.map { "#\($0.id)" } ?? "")
    }

    /// Pede o envio do rascunho da conversa. Devolve `false` se não há como enviar ou já há um envio igual pendente.
    func requestMessage(in conversation: Conversation, replyTo: TeamsMessage?, on connector: ConnectorID) -> Bool {
        guard let port = composition.port(connector, (any MessagingPort).self) else { return false }
        let key = Self.messageDraftKey(conversation, replyTo: replyTo)
        let text = (messageDrafts[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let place = conversation.kind == .channel ? "\(conversation.detail ?? "Equipe") › \(conversation.title)" : conversation.title
        let start = Date().addingTimeInterval(-5)
        let preview = text.count > 280 ? String(text.prefix(280)) + "…" : text
        let recipients = conversation.kind == .chat ? AppText.verbatim(conversation.detail ?? conversation.title) : AppText("app.channelMembers", "Membros do canal \(conversation.title)", conversation.title)
        let accepted = operations.request(OperationRequest(
            kind: "teams-send-\(key)",
            title: replyTo == nil ? AppText("app.sendMessageInTeams", "Enviar mensagem no Teams") : AppText("app.replyInThread", "Responder na thread"),
            target: replyTo.map { "\(place) · thread de \($0.author)" } ?? place,
            targetText: replyTo.map { AppText("app.threadBy", "\(place) · thread de \($0.author)", place, $0.author) },
            account: account(connector),
            detail: AppText("app.sendPreview", "Para: \(recipients)\n“\(preview)”", recipients, preview),
            reconcile: { (try? await port.findSent(text, in: conversation, replyTo: replyTo, since: start)) != nil }) { [self] in
                do {
                    _ = try await port.send(text, in: conversation, replyTo: replyTo)
                    // O rascunho só é apagado após a confirmação do serviço.
                    if messageDrafts[key]?.trimmingCharacters(in: .whitespacesAndNewlines) == text { messageDrafts[key] = nil }
                    return .confirmed
                } catch let e as URLError where e.code == .timedOut || e.code == .networkConnectionLost {
                    return .unknown
                } catch {
                    return .recoverableFailure(WorkErrorText.describe(error))
                }
            })
        if !accepted { showToast(AppText("app.anIdenticalMessageIsAlreadyBeing", "Já existe um envio igual em andamento ou aguardando verificação.")) }
        return accepted
    }
}
