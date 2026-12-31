import Adapters
import Application
import Domain
import Foundation

/// Folha que grava a especificação no card: texto editável, diferença e resultado.
@MainActor
@Observable
final class RefinementPublisher: Identifiable {
    /// O que será gravado, calculado para um texto e uma leitura do card.
    private struct Preview {
        var content: String
        var source: RefinementCardSource
        /// Texto sem caminhos locais.
        var clean: String
        /// Descrição inteira; `nil` quando o bloco anterior está danificado.
        var text: String?
        var mentions: [RefinementCardReference]
    }

    let sessionID: SessionID
    let refinementID: UUID
    let card: RefinementCardReference
    let account: String?
    let revision: Int
    var content: String
    /// Outros cards citados na sessão, cujos dados não podem ir para este.
    var others: [RefinementCardReference]
    fileprivate(set) var source: RefinementCardSource?
    fileprivate(set) var isBusy = false
    /// A última gravação ficou sem resposta.
    fileprivate(set) var isUncertain = false
    fileprivate(set) var message: AppText?
    private var preview: Preview?

    fileprivate init(sessionID: SessionID, refinement: RequirementRefinement, revision: Int, content: String, others: [RefinementCardReference]) {
        self.sessionID = sessionID
        refinementID = refinement.id
        card = refinement.card
        account = refinement.account
        self.revision = revision
        self.content = content
        self.others = others
    }

    private var current: Preview? { preview.flatMap { $0.content == content && $0.source == source ? $0 : nil } }
    /// Última prévia calculada; continua à vista enquanto a próxima não chega.
    var proposed: String? { preview?.text }

    /// Por que este texto não pode ser gravado.
    var problem: AppText? {
        guard let current else { return nil }
        guard let text = current.text else {
            return AppText("app.theDescriptionHasAMissingOr", "A descrição tem um marcador do refinamento faltando ou repetido. Corrija ou apague os marcadores no card; nada foi alterado.")
        }
        if current.clean.allSatisfy(\.isWhitespace) { return AppText("app.writeTheTextThatGoesInto", "Escreva o texto que vai para o card.") }
        if !current.mentions.isEmpty {
            return AppText("app.theTextIncludesDataFromAnother", "O texto traz dados de outro card (\(current.mentions.map(\.label).joined(separator: ", "))). Tire o título ou o link dele.", current.mentions.map(\.label).joined(separator: ", "))
        }
        return text == current.source.original ? AppText("app.theCardAlreadyHasThisText", "O card já tem este texto.") : nil
    }

    var canConfirm: Bool { !isBusy && !isUncertain && current != nil && problem == nil }

    /// Recalcula a prévia fora da thread principal.
    func refresh() async {
        guard let source else { return }
        let content = content, others = others
        let result = await Self.preview(content, source, others)
        if content == self.content, source == self.source { preview = result }
    }

    @concurrent private nonisolated static func preview(_ content: String, _ source: RefinementCardSource,
                                                        _ others: [RefinementCardReference]) async -> Preview {
        let clean = CardBlock.withoutLocalPaths(content, workspace: nil)
        return Preview(content: content, source: source, clean: clean, text: try? CardBlock.writing(clean, into: source.original, format: source.format),
                       mentions: CardBlock.mentions(of: others, in: clean))
    }

    fileprivate var confirmed: (text: String, clean: String, source: RefinementCardSource)? {
        guard canConfirm, let current, let text = current.text else { return nil }
        return (text, current.clean, current.source)
    }
}

/// Gravação enviada cuja resposta se perdeu.
struct UncertainPublication {
    var content: String
    var sessionID: SessionID
    var refinementID: UUID
    var revision: Int
    var wasFound = false
}

extension AppModel {
    private static let publishing = "refinement-card"

    private func writer(_ card: RefinementCardReference) -> (any RefinementCardWritingPort)? {
        composition.port(card.source, (any RefinementCardWritingPort).self)
    }

    func canPublishRefinement(_ id: SessionID) -> Bool {
        guard let refinement = sessions.projection(id)?.refinement, refinement.phase != .cancelled, refinement.phase != .loading,
              refinement.latestRevision?.isValid == true else { return false }
        return sessions.refinementAccountIssue(id) == nil && writer(refinement.card) != nil
    }

    /// Abre a folha com o texto montado da revisão mais recente e lê a descrição atual.
    func openRefinementPublishing(_ id: SessionID) async {
        guard refinementPublisher == nil, canPublishRefinement(id), let session = sessions.session(id), let refinement = session.refinement,
              let revision = refinement.latestRevision,
              let specification = session.messages.last(where: { $0.id == revision.messageID })?.text else { return }
        let items = session.context + session.messages.flatMap(\.contextSnapshot)
        let others = RefinementEligibility.cards(in: items, picks: Set(items.map(\.id))).filter { $0.id != refinement.card.id }
        let publisher = RefinementPublisher(
            sessionID: id, refinement: refinement, revision: revision.number,
            content: CardBlock.content(specification: specification, revision: revision.number, workspace: session.workingDirectory), others: others)
        publisher.isUncertain = operations.state(for: Self.publishing, target: refinement.card.id) == .unknown
        refinementPublisher = publisher
        await loadCard(for: publisher)
    }

    func loadCard(for publisher: RefinementPublisher) async {
        guard !publisher.isBusy, let port = writer(publisher.card) else { return }
        publisher.isBusy = true
        defer { publisher.isBusy = false }
        do {
            publisher.source = try await port.cardSource(publisher.card)
            publisher.message = nil
        } catch {
            publisher.message = WorkErrorText.describe(error)
        }
    }

    /// A folha é a confirmação: mostrou destino, conta e diferença. A execução única e o resultado incerto ficam com `operations`.
    func confirmRefinementPublishing() async {
        guard let publisher = refinementPublisher, let sent = publisher.confirmed, let port = writer(publisher.card) else { return }
        guard sessions.session(publisher.sessionID)?.refinement?.id == publisher.refinementID else {
            publisher.message = AppText("app.thisSessionsRefinementChangedCloseAnd", "O refinamento desta sessão mudou. Feche e abra a atualização de novo.")
            return
        }
        if let issue = sessions.refinementAccountIssue(publisher.sessionID) {
            publisher.message = issue
            return
        }
        let target = publisher.card.id
        uncertainPublications[target] = UncertainPublication(content: sent.clean, sessionID: publisher.sessionID, refinementID: publisher.refinementID,
                                                             revision: publisher.revision)
        var failure: Error?
        let request = OperationRequest(kind: Self.publishing, title: AppText("app.updateLabel", "Atualizar \(publisher.card.label)", publisher.card.label), target: target, account: publisher.account,
                                       reconcile: { [weak self] in self?.uncertainPublications[target]?.wasFound ?? false }) {
            do {
                try await port.write(sent.text, to: sent.source)
                return .confirmed
            } catch CommandError.timedOut {
                return .unknown
            } catch {
                failure = error
                return .recoverableFailure(WorkErrorText.describe(error))
            }
        }
        guard operations.request(request) else { return }
        publisher.isBusy = true
        publisher.message = nil
        await operations.confirm()
        operations.clearMessage()
        publisher.isBusy = false
        switch operations.state(for: Self.publishing, target: target) {
        case .confirmed: finishPublishing(target)
        case .unknown:
            publisher.isUncertain = true
            publisher.message = AppText("app.theServiceDidntRespondCheckThe", "O serviço não respondeu. Verifique no card antes de tentar de novo.")
        default:
            uncertainPublications[target] = nil
            if case WorkError.conflict? = failure {
                await loadCard(for: publisher)
                if publisher.message == nil { publisher.message = AppText("app.theCardChangedAndNothingWas", "O card mudou e nada foi gravado. Confira a nova diferença e confirme outra vez.") }
            } else {
                publisher.message = failure.map(WorkErrorText.describe)
            }
        }
    }

    /// Relê o card e procura o bloco enviado. Sem conseguir ler, a dúvida continua.
    func verifyRefinementPublishing() async {
        guard let publisher = refinementPublisher, publisher.isUncertain else { return }
        let target = publisher.card.id
        await loadCard(for: publisher)
        guard publisher.message == nil, let source = publisher.source, let sent = uncertainPublications[target] else { return }
        let found = CardBlock.holds(sent.content, in: source.original, format: source.format)
        uncertainPublications[target]?.wasFound = found
        await operations.reconcile(kind: Self.publishing, target: target)
        publisher.isUncertain = false
        if found {
            finishPublishing(target)
        } else {
            uncertainPublications[target] = nil
            publisher.message = AppText("app.theBlockIsntInTheCard", "O bloco não está no card: a gravação não aconteceu. Confira a diferença e confirme de novo.")
        }
    }

    private func finishPublishing(_ target: String) {
        guard let sent = uncertainPublications.removeValue(forKey: target) else { return }
        sessions.notePublication(sent.sessionID, refinement: sent.refinementID, revision: sent.revision)
        refinementPublisher = nil
        showToast(AppText("app.cardUpdatedWithRevisionRevision", "Card atualizado com a revisão \(sent.revision).", "\(sent.revision)"))
        workRefreshToken += 1
    }
}
