import Domain

/// Campo de configuração declarado por um conector (caminho do executável, host, organização,
/// projeto). Só o tipo `secret` guarda credencial, e ela nunca passa pelas preferências. Configurações os exibe sem lógica específica do conector.
public struct ConnectorConfigurationField: Hashable, Sendable, Identifiable {
    public enum Kind: Hashable, Sendable { case executablePath, text, choice([String]), secret }
    public let key: String
    public let label: AppText
    public let help: AppText
    public let placeholder: AppText
    public let kind: Kind
    public var id: String { key }

    public init(key: String, label: AppText, help: AppText, placeholder: AppText = .verbatim(""), kind: Kind = .text) {
        self.key = key
        self.label = label
        self.help = help
        self.placeholder = placeholder
        self.kind = kind
    }
}

/// Conectores com configuração local implementam este protocolo opcional.
public protocol ConnectorConfigurable: Sendable {
    var configurationFields: [ConnectorConfigurationField] { get }
    func apply(configuration: [String: String]) async
}

/// Conectores que recebem uma credencial da pessoa (campos `secret`). O valor vai direto para o
/// `SecretStore`: não entra em `apply(configuration:)`, nas preferências nem no estado salvo.
public protocol ConnectorSecretsConfigurable: Sendable {
    /// Informa se há valor salvo, sem lê-lo.
    func hasSecret(_ key: String) async -> Bool
    /// `nil` ou vazio apaga o valor.
    func setSecret(_ value: String?, for key: String) async throws
}

/// Armazenamento de credenciais do próprio app (Keychain em produção, memória nos testes).
public protocol SecretStore: Sendable {
    func contains(account: String) -> Bool
    func read(account: String) throws -> String?
    func save(_ secret: String, account: String) throws
    func delete(account: String) throws
}
