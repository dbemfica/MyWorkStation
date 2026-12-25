import Foundation
import Application

/// Segredos em memória para testes: nunca toca no Keychain.
public final class InMemorySecretStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: String]
    public init(_ values: [String: String] = [:]) { self.values = values }
    public var accounts: [String] { lock.withLock { values.keys.sorted() } }
    public func contains(account: String) -> Bool { lock.withLock { values[account] != nil } }
    public func read(account: String) throws -> String? { lock.withLock { values[account] } }
    public func save(_ secret: String, account: String) throws { lock.withLock { values[account] = secret } }
    public func delete(account: String) throws { lock.withLock { values[account] = nil } }
}
