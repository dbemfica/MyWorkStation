import Foundation

/// Operação com efeito externo (publicação, merge, mensagem, disparo).
/// Bloqueia disparo duplicado e exige reconciliação após resultado desconhecido.
public struct ExternalOperation: Hashable, Sendable {
    public enum State: Hashable, Sendable {
        case awaitingConfirmation
        case pending
        case confirmed
        case recoverableFailure(AppText)
        case unknown
    }
    public enum Outcome: Hashable, Sendable {
        case confirmed
        case recoverableFailure(AppText)
        case unknown
    }

    public let localID: UUID
    public let kind: String
    public let target: String
    public private(set) var state: State = .awaitingConfirmation
    public private(set) var attempts = 0

    public init(localID: UUID = UUID(), kind: String, target: String) {
        self.localID = localID
        self.kind = kind
        self.target = target
    }

    public var canRetry: Bool {
        if case .recoverableFailure = state { return true }
        return false
    }

    /// Retorna `false` quando o disparo deve ser bloqueado.
    public mutating func begin() -> Bool {
        switch state {
        case .awaitingConfirmation, .recoverableFailure:
            state = .pending
            attempts += 1
            return true
        case .pending, .confirmed, .unknown:
            return false
        }
    }

    public mutating func finish(_ outcome: Outcome) {
        guard state == .pending else { return }
        switch outcome {
        case .confirmed: state = .confirmed
        case .recoverableFailure(let reason): state = .recoverableFailure(reason)
        case .unknown: state = .unknown
        }
    }

    /// Após consultar o estado remoto: se encontrado, confirma; senão permite nova tentativa.
    public mutating func reconciled(found: Bool) {
        guard state == .unknown else { return }
        state = found ? .confirmed : .recoverableFailure(AppText("domain.notConfirmedByTheService", "Não confirmado no serviço"))
    }
}
