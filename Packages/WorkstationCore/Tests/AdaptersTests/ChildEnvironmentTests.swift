import Testing
@testable import Adapters

@Suite("Ambiente final dos subprocessos")
struct ChildEnvironmentTests {
    @Test("o subprocesso recebe os extras operacionais e descarta credenciais da base e dos extras")
    func runnerSanitizesMergedEnvironment() async throws {
        let runner = ProcessRunner(environment: [
            "PATH": "/usr/bin:/bin", "OPENAI_API_KEY": "sintetico", "GIT_INDEX_FILE": "/base",
            "SSH_AUTH_SOCK": "/simulado/agente",
        ])
        // O processo local só devolve um status; nenhum valor do ambiente é impresso.
        let check = """
            test -z "${OPENAI_API_KEY+x}" && test -z "${APP_TEST_TOKEN+x}" &&
            test "$GIT_INDEX_FILE" = /extra && test "$SSH_AUTH_SOCK" = /simulado/agente
            """
        let result = try await runner.run(
            "/bin/sh", ["-c", check], workingDirectory: nil, timeout: 5,
            environment: ["GIT_INDEX_FILE": "/extra", "APP_TEST_TOKEN": "sintetico"]
        )
        #expect(result.exitCode == 0)
    }

    @Test("o shell mantém as variáveis operacionais sem copiar credenciais injetadas")
    func localShellSanitizesInjectedEnvironment() {
        let shell = LocalShellCommand(environment: [
            "PATH": "/bin", "APP_TEST_TOKEN": "sintetico", "TERM": "outro",
        ])
        let environment = shell.childEnvironment(directory: "/projeto")
        let hasBlockedVariable = environment.keys.contains("APP_TEST_TOKEN")
        #expect(!hasBlockedVariable)
        #expect(environment["PATH"] == "/bin")
        #expect(environment["TERM"] == "dumb")
        #expect(environment["PWD"] == "/projeto")
        #expect(environment["MW_TERMINAL"] == "1")
    }

    @Test("nomes convencionais de credenciais são filtrados sem afetar variáveis operacionais")
    func providerSpecificCredentialNamesAreBlocked() {
        let environment = EnvironmentSanitizer.sanitize([
            "pgpassword": "sintetico", "MYSQL_PWD": "sintetico",
            "REDISCLI_AUTH": "sintetico", "DOCKER_AUTH_CONFIG": "sintetico",
            "SSH_AUTH_SOCK": "/simulado/agente", "GIT_INDEX_FILE": "/indice", "TERM": "dumb",
        ])
        let operationalValuesOnly = environment == [
            "SSH_AUTH_SOCK": "/simulado/agente", "GIT_INDEX_FILE": "/indice", "TERM": "dumb",
        ]
        #expect(operationalValuesOnly)
    }
}
