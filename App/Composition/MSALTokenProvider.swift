import AppKit
import MSAL
import Domain
import Application
import Adapters

/// Login Microsoft delegado com MSAL (cliente público, sem segredo). O cache de tokens fica
/// sob gestão do MSAL no Keychain privado do app; o app só recebe o token para o cabeçalho.
@MainActor
final class MSALTokenProvider: AccessTokenProvider {
    static let redirectURI = "msauth.local.myworkstation.app://auth"
    private var application: MSALPublicClientApplication?
    private var configured: (clientID: String, tenant: String)?

    func configure(clientID: String, tenant: String) async throws {
        if configured?.clientID == clientID, configured?.tenant == tenant, application != nil { return }
        guard let url = URL(string: "https://login.microsoftonline.com/\(tenant)") else { throw TokenError.registrationMissing }
        let authority = try MSALAADAuthority(url: url)
        let config = MSALPublicClientApplicationConfig(clientId: clientID, redirectUri: Self.redirectURI, authority: authority)
        // Keychain privado do app (sem grupo compartilhado com outros aplicativos).
        config.cacheConfig.keychainSharingGroup = Bundle.main.bundleIdentifier ?? "local.myworkstation.app"
        application = try MSALPublicClientApplication(configuration: config)
        configured = (clientID, tenant)
    }

    private func account() -> MSALAccount? { (try? application?.allAccounts())??.first }

    func currentAccount() async -> DelegatedAccount? {
        account().map { DelegatedAccount(username: $0.username ?? "Conta Microsoft", tenantID: $0.homeAccountId?.tenantId) }
    }

    func signIn(scopes: [String]) async throws -> DelegatedAccount {
        guard let application else { throw TokenError.registrationMissing }
        guard let controller = NSApp.keyWindow?.contentViewController ?? NSApp.windows.first(where: \.isVisible)?.contentViewController else {
            throw TokenError.failed(NormalizedError(code: "teams-msal", message: AppText("app.openTheAppWindowToSign", "Abra a janela do app para entrar.")))
        }
        let parameters = MSALInteractiveTokenParameters(scopes: scopes, webviewParameters: MSALWebviewParameters(authPresentationViewController: controller))
        parameters.promptType = .selectAccount
        let result: MSALResult = try await withCheckedThrowingContinuation { continuation in
            application.acquireToken(with: parameters) { result, error in
                if let result { continuation.resume(returning: result) } else { continuation.resume(throwing: Self.map(error)) }
            }
        }
        return DelegatedAccount(username: result.account.username ?? "Conta Microsoft", tenantID: result.tenantProfile.tenantId)
    }

    func token(scopes: [String]) async throws -> String {
        guard let application else { throw TokenError.registrationMissing }
        guard let account = account() else { throw TokenError.noAccount }
        let parameters = MSALSilentTokenParameters(scopes: scopes, account: account)
        let result: MSALResult = try await withCheckedThrowingContinuation { continuation in
            application.acquireTokenSilent(with: parameters) { result, error in
                if let result { continuation.resume(returning: result) } else { continuation.resume(throwing: Self.map(error)) }
            }
        }
        return result.accessToken
    }

    func signOut() async {
        guard let application, let account = account() else { return }
        try? application.remove(account)
    }

    /// Normaliza erros do MSAL sem expor tokens ou detalhes sensíveis.
    nonisolated static func map(_ error: Error?) -> TokenError {
        guard let error = error as NSError?, error.domain == MSALErrorDomain else {
            return .failed(NormalizedError(code: "teams-msal", message: AppText("app.microsoftSignInFailed", "Falha no login Microsoft.")))
        }
        let description = [error.userInfo[MSALErrorDescriptionKey] as? String, error.userInfo[MSALOAuthErrorKey] as? String]
            .compactMap { $0 }.joined(separator: " ")
        if description.contains("AADSTS65001") || description.contains("AADSTS90094") || description.contains("consent") {
            return .consentRequired("delegada")
        }
        if description.contains("AADSTS53003") || description.contains("AADSTS530") {
            return .policyBlocked(AppText("app.policyBlocked", "Bloqueado por uma política de acesso condicional da organização."))
        }
        switch error.code {
        case -50005: return .cancelled
        case -50002, -50004: return .interactionRequired
        case -50003: return .consentRequired("solicitada")
        default:
            return .failed(NormalizedError(code: "teams-msal", message: AppText("app.microsoftSignInFailed", "Falha no login Microsoft."),
                                           recovery: AppText.verbatim(DiagnosticRedactor.redact(String(description.prefix(200))))))
        }
    }
}
