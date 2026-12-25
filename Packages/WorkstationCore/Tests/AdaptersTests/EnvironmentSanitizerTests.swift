import Testing
@testable import Adapters

@Suite("Ambiente de subprocessos")
struct EnvironmentSanitizerTests {
    @Test func removesKeyAndTokenVariables() {
        let env = [
            "PATH": "/usr/bin",
            "OPENAI_API_KEY": "x",
            "ANTHROPIC_API_KEY": "x",
            "GH_TOKEN": "x",
            "GITHUB_TOKEN": "x",
            "AZURE_DEVOPS_EXT_PAT": "x",
            "CODEX_API_KEY": "x",
            "HOME": "/Users/test",
        ]
        let clean = EnvironmentSanitizer.sanitize(env)
        #expect(clean == ["PATH": "/usr/bin", "HOME": "/Users/test"])
    }
}
