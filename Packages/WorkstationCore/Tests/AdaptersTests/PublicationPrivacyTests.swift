import Testing
@testable import Adapters

@Suite("Privacidade de credenciais")
struct PublicationPrivacyTests {
    @Test func subprocessesDoNotInheritSecrets() {
        let keys = ["AWS_SECRET_ACCESS_KEY", "AWS_SESSION_TOKEN", "DATABASE_URL", "NPM_TOKEN",
                    "redis_password", "GIT_ASKPASS_TOKEN", "PRIVATE_KEY", "ARM_CLIENT_SECRET",
                    "AZURE_DEVOPS_EXT_PAT", "API_KEY", "TOKEN", "SSH_PRIVATE_KEY", "DATABASE_URI"]
        var env = Dictionary(uniqueKeysWithValues: keys.map { ($0, "fictício") })
        env["HOME"] = "/home/teste"
        env["PATH"] = "/bin"
        env["SSH_AUTH_SOCK"] = "/tmp/agente"
        #expect(EnvironmentSanitizer.sanitize(env) == ["HOME": "/home/teste", "PATH": "/bin", "SSH_AUTH_SOCK": "/tmp/agente"])
    }

    @Test func diagnosticsHideStructuredSecretsAndStandaloneTokens() {
        let json = #"{"access_token":"valor fictício","password":"abc\"def","api-key": "chave","pat":"teste","status":403}"#
        let clean = DiagnosticRedactor.redact(json)
        #expect(clean == #"{"access_token":"[oculto]","password":"[oculto]","api-key": "[oculto]","pat":"[oculto]","status":403}"#)
        let modern = String(repeating: "A1", count: 38) + "AZDO" + "abc1"
        let legacy = String(repeating: "ab12", count: 13)
        let github = "github_" + "pat_" + String(repeating: "ab12", count: 20)
        for token in [modern, legacy, github] {
            #expect(DiagnosticRedactor.redact("erro \(token).") == "erro [oculto].")
        }
        #expect(DiagnosticRedactor.redact("DATABASE_URL=postgres://pessoa:valor@exemplo.test/db") == "DATABASE_URL=[oculto]")
        #expect(DiagnosticRedactor.redact("AWS_SECRET_ACCESS_KEY=valor") == "AWS_SECRET_ACCESS_KEY=[oculto]")
    }

    @Test func mcpShowsOnlySafeTransportDetails() {
        let url = "https://ana:senha@exemplo.test:8443/mcp?chave=segredo#privado"
        #expect(LocalToolsSource.transport(url: url, type: nil, command: nil, args: []) == "http · https://exemplo.test:8443/mcp")
        #expect(LocalToolsSource.transport(url: "https://exemplo.test/token/segredo", type: nil, command: nil, args: []) == "http · https://exemplo.test/…")
        #expect(!LocalToolsSource.transport(url: "inválida?token=segredo", type: nil, command: nil, args: []).contains("segredo"))
        let args = ["-y", "pacote", "--token", "segredo", "--header=valor", "privado"]
        #expect(LocalToolsSource.transport(url: nil, type: nil, command: "npx", args: args) == "stdio · npx -y pacote …")
        #expect(!LocalToolsSource.transport(url: nil, type: nil, command: "servidor --key=segredo", args: []).contains("segredo"))
    }
}
