import Foundation
import Domain
import Application

/// Serviço de cards simulado: devolve o que o teste definir e registra cada leitura.
public final class FakeRefinementCards: RefinementCardPort, @unchecked Sendable {
    private let lock = NSLock()
    private var _card: RefinementCard
    private var _failure: WorkError?
    private var _isHeld = false
    private var _reads: [RefinementCardReference] = []

    public init(_ card: RefinementCard) { _card = card }

    public var card: RefinementCard { get { lock.withLock { _card } } set { lock.withLock { _card = newValue } } }
    public var failure: WorkError? { get { lock.withLock { _failure } } set { lock.withLock { _failure = newValue } } }
    /// Segura as leituras até voltar a `false`.
    public var isHeld: Bool { get { lock.withLock { _isHeld } } set { lock.withLock { _isHeld = newValue } } }
    public var reads: [RefinementCardReference] { lock.withLock { _reads } }

    public func refinementCard(_ reference: RefinementCardReference) async throws -> RefinementCard {
        lock.withLock { _reads.append(reference) }
        let answer = card
        while isHeld { try? await Task.sleep(for: .milliseconds(2)) }
        if let failure { throw failure }
        return answer
    }

    public static func sample(comments: Int = 0) -> RefinementCard {
        RefinementCard(reference: RefinementCardReference(source: RepositoryReference.gitHub, kind: .issue, number: 42, scope: "exemplo/app",
                                                          title: "Filtro", link: URL(string: "https://exemplo.test/42")),
                       title: "Filtro", text: "Filtrar sessões", criteria: nil, state: "Aberta", type: "Issue", version: "v1",
                       comments: (0..<comments).map { .init(author: "pessoa", date: Date(timeIntervalSince1970: Double($0)), text: "Comentário \($0)") },
                       attachments: [])
    }

    /// Especificação sintética com as dez seções; `blocking` troca as pendências.
    public static func specification(goal: String = "Filtrar a lista.", blocking: String = "Nenhuma") -> String {
        SpecificationSection.allCases.enumerated().map { index, section in
            let content = switch section {
            case .goal: goal
            case .functional: "- RF-001: filtrar por estado (origem: card)"
            case .acceptance: "- CA-01: só o estado escolhido aparece (RF-001)"
            case .blocking: blocking
            default: "Conteúdo sintético."
            }
            return "## \(index + 1). \(section.title)\n\n\(content)"
        }.joined(separator: "\n\n")
    }
}
