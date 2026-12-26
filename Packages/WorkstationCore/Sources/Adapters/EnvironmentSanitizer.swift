/// Remove do ambiente de subprocessos variáveis que trocariam silenciosamente o
/// método de autenticação (chaves de API, PATs e tokens colados).
public enum EnvironmentSanitizer {
    private static let blockedNames = [
        "API_KEY", "APIKEY", "PAT", "TOKEN", "ACCESSTOKEN", "SECRET", "PASSWORD", "PASSWD",
        "PRIVATE_KEY", "SECRET_ACCESS_KEY", "DATABASE_URL", "DATABASE_URI", "CONNECTION_STRING",
    ]
    /// Nomes convencionais que carregam credenciais e não seguem os sufixos acima.
    private static let providerCredentialNames: Set<String> = [
        "PGPASSWORD", "MYSQL_PWD", "REDISCLI_AUTH", "DOCKER_AUTH_CONFIG",
    ]

    public static func isBlocked(_ name: String) -> Bool {
        let upper = name.uppercased()
        return providerCredentialNames.contains(upper)
            || blockedNames.contains { upper == $0 || upper.hasSuffix("_" + $0) }
    }

    public static func sanitize(_ environment: [String: String]) -> [String: String] {
        environment.filter { !isBlocked($0.key) }
    }
}
