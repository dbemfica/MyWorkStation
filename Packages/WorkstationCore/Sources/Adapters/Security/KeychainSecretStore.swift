import Foundation
import Security
import Domain
import Application

/// Senhas genéricas no Keychain de login, sem sincronização com o iCloud. Os testes usam
/// `InMemorySecretStore`; este adaptador é conferido à mão.
public struct KeychainSecretStore: SecretStore {
    let service: String
    public init(service: String) { self.service = service }

    private func query(_ account: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
    }

    /// Não pede o valor, então o macOS não solicita autorização.
    public func contains(account: String) -> Bool {
        SecItemCopyMatching(query(account) as CFDictionary, nil) == errSecSuccess
    }

    public func read(account: String) throws -> String? {
        var q = query(account)
        q[kSecReturnData] = true
        q[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw Self.error(AppText("keychain.readFailed", "Não foi possível ler a credencial no Keychain (código \(status)).", "\(status)")) }
        return String(data: data, encoding: .utf8)
    }

    public func save(_ secret: String, account: String) throws {
        let data = Data(secret.utf8)
        var status = SecItemUpdate(query(account) as CFDictionary, [kSecValueData: data] as CFDictionary)
        if status == errSecItemNotFound {
            var q = query(account)
            q[kSecValueData] = data
            q[kSecAttrLabel] = "My Workstation (\(account))"
            status = SecItemAdd(q as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Self.error(AppText("keychain.saveFailed", "Não foi possível salvar a credencial no Keychain (código \(status)).", "\(status)")) }
    }

    public func delete(account: String) throws {
        let status = SecItemDelete(query(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Self.error(AppText("keychain.deleteFailed", "Não foi possível apagar a credencial no Keychain (código \(status)).", "\(status)")) }
    }

    private static func error(_ message: AppText) -> WorkError {
        .failed(NormalizedError(code: "keychain", message: message,
                                recovery: AppText("adapters.allowMyWorkstationAccessAndTry", "Autorize o acesso do My Workstation e tente de novo.")))
    }
}
